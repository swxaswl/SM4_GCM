# -*- coding: utf-8 -*-
"""remote_tp_measure.py — TC-TP 吞吐实测远端执行（验证门首棒〔D-2026-12-09-2〕）

用法：python scripts/remote_tp_measure.py
步骤：上传 tb/feature/tb_tp_measure.sv -> make 编译 -> simv 两组（FIXED/RANDOM）
      -> 形式化工具 license 探测 -> 日志回传 sim/logs/20261209_tp_measure/
口径：判据零改动；实测不达标如实报（judge=FAIL 原样保留）。
"""
import io
import os
import shlex
import sys

import paramiko

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")
HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
RROOT = "/home/songwenlong/work/SM4_GCM"
LROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
ARCH = os.path.join(LROOT, "sim", "logs", "20261209_tp_measure")

ssh = paramiko.SSHClient()
ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
ssh.connect(HOST, username=USER, password=PW, timeout=20)


def run(cmd, timeout=1200):
    print(f">>> {cmd}")
    stdin, stdout, stderr = ssh.exec_command("bash -lc " + shlex.quote(cmd), timeout=timeout)
    out = stdout.read().decode("utf-8", "replace")
    err = stderr.read().decode("utf-8", "replace")
    rc = stdout.channel.recv_status() if False else 0
    print(out[-4000:])
    if err.strip():
        print("[STDERR]", err[-1500:])
    return out, err


os.makedirs(ARCH, exist_ok=True)
_m = ssh.exec_command(f"mkdir -p {RROOT}/tb/feature {RROOT}/sim/vcs_work/log")
_m[1].channel.recv_exit_status()
sftp = ssh.open_sftp()
sftp.put(os.path.join(LROOT, "tb", "feature", "tb_tp_measure.sv"),
         f"{RROOT}/tb/feature/tb_tp_measure.sv")
print("[SFTP] tb_tp_measure.sv uploaded")

# 1) 编译（lib_rtl + lib_tb，TB=tb_tp_measure，tb/feature 自动发现）
run(f"cd {RROOT}/sim && source /opt/tools/synopsys/env.sh 2>/dev/null; "
    f"make flists run_analysis run_elaboration TB=tb_tp_measure 2>&1 | tail -25", timeout=1800)

# 2) 对照冒烟：旁路模式（MODE=1 直通，定位数据通路 vs 密钥/上下文通路）
run(f"cd {RROOT}/sim && ./vcs_work/simv_tb_tp_measure +TP_DIST=FIXED +TP_SEED=1 "
    f"+TP_PHASES=A +TP_PPS=2 +TP_BYPASS -l vcs_work/log/tp_smoke_bypass.log 2>&1 | "
    f"grep -E 'HB|TP-MEAS|TESTCASE|XOR|TP-WARN|TP-TIMEOUT|TB_RESULT|ERR-PULSE|DRV' | head -30",
    timeout=600)

# 2) 实测：FIXED（定长 64KB）/ RANDOM（随机≥1500B），全相位 A=TP-1 B=TP-1D C=TP-1F V=补比对 D=TP-2
logs = ["vcs_work/log/tp_smoke_bypass.log"]
for dist, seed in (("FIXED", 1), ("RANDOM", 1)):
    log = f"vcs_work/log/tp_measure_{dist}_s{seed}.log"
    run(f"cd {RROOT}/sim && ./vcs_work/simv_tb_tp_measure +TP_DIST={dist} +TP_SEED={seed} "
        f"+TP_PHASES=ABCVD -l {log} 2>&1 | grep -E 'TP-MEAS|TESTCASE|XOR|TP-SUMMARY|TP-WARN|TP-TIMEOUT|TB_RESULT|ERR-PULSE|FD-CONSIST|====' ",
        timeout=2400)
    logs.append(log)

# 3) 形式化工具 license 探测（验证门 F1~F8 前置）
run("echo '== which =='; "
    "which vcf vcformal jaspergold jg sby yosys symbiyosys verilator vlogan vcs urg 2>/dev/null; "
    "echo '== /opt =='; ls /opt 2>/dev/null; "
    "echo '== synopsys2023 =='; ls /opt/synopsys2023 2>/dev/null; "
    "echo '== vc dir =='; ls /opt/synopsys2023/vc 2>/dev/null; ls /opt/synopsys2023/vc/*/bin 2>/dev/null | head -30; "
    "echo '== fm/spyglass/scl =='; ls /opt/synopsys2023/fm 2>/dev/null; ls /opt/synopsys2023/spyglass 2>/dev/null; "
    "ls -d /opt/synopsys2023/scl/*/linux64/bin 2>/dev/null; "
    "echo '== /opt/Synopsys =='; ls /opt/Synopsys 2>/dev/null | head -20; "
    "echo '== formal dirs =='; "
    "ls -d /opt/cadence* /opt/jasper* /opt/cad* 2>/dev/null; "
    "echo '== find =='; "
    "find /opt -maxdepth 4 \\( -iname '*jasper*' -o -iname 'vcf' -o -iname 'vcf_bin' -o -iname 'sby' -o -iname 'yosys' \\) 2>/dev/null | head -10; "
    "echo '== versions =='; yosys -V 2>/dev/null; sby --version 2>/dev/null; "
    "echo '== lmstat =='; find /opt/synopsys2023/scl /opt/Synopsys -maxdepth 4 -name 'lmutil' 2>/dev/null | head -3")

# 4) 日志回传
for log in logs:
    try:
        sftp.get(f"{RROOT}/sim/{log}", os.path.join(ARCH, os.path.basename(log)))
        print(f"[SFTP] <- {log}")
    except Exception as e:  # noqa: BLE001
        print(f"[SFTP][WARN] {log}: {e}")
sftp.close()
ssh.close()
print("==== remote_tp_measure done ====")
