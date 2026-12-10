# -*- coding: utf-8 -*-
"""remote_def3_wave.py — DEF-2026-12-09-3 波形收敛一次性脚本（D-2）

上传 tb_tp_measure.sv（含 +TP_PROBE 打点）-> make 重编 TB（lib_rtl 复用）->
byp smoke（原参数 +TP_PROBE）-> 回传 simv 日志 + def3_probe.log 到
sim/logs/20261209_def3_wave/。红线：RTL 零改动，仅 TB 侧层级引用打点。
"""
import io
import os
import shlex
import sys

import paramiko

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")
HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
RROOT = "/home/songwenlong/work/SM4_GCM"
LROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
ARCH = os.path.join(LROOT, "sim", "logs", "20261209_def3_wave")

ssh = paramiko.SSHClient()
ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
ssh.connect(HOST, username=USER, password=PW, timeout=20)


def run(cmd, timeout=1800):
    print(f">>> {cmd}")
    stdin, stdout, stderr = ssh.exec_command("bash -lc " + shlex.quote(cmd), timeout=timeout)
    out = stdout.read().decode("utf-8", "replace")
    err = stderr.read().decode("utf-8", "replace")
    print(out[-5000:])
    if err.strip():
        print("[STDERR]", err[-1500:])
    return out, err


os.makedirs(ARCH, exist_ok=True)
_m = ssh.exec_command(f"mkdir -p {RROOT}/tb/feature {RROOT}/sim/vcs_work/log {RROOT}/sim/run_def3")
_m[1].channel.recv_exit_status()
sftp = ssh.open_sftp()
sftp.put(os.path.join(LROOT, "tb", "feature", "tb_tp_measure.sv"),
         f"{RROOT}/tb/feature/tb_tp_measure.sv")
print("[SFTP] tb_tp_measure.sv uploaded")

# 1) 重编 TB（lib_rtl 已有可复用；make 全流程 flists+analysis+elaboration）
out, _ = run(f"cd {RROOT}/sim && source /opt/tools/synopsys/env.sh 2>/dev/null; "
             f"make flists run_analysis run_elaboration TB=tb_tp_measure 2>&1 | tail -15",
             timeout=1800)
if "Error" in out or "error" in out.lower().split("0 error")[0][-200:]:
    print("[WARN] 编译输出含 error 字样，人工确认（不重试，按停滞纪律）")

# 2) byp smoke（原参数）+ 打点。在 run_def3 目录跑，def3_probe.log 落该目录。
run(f"cd {RROOT}/sim/run_def3 && ../vcs_work/simv_tb_tp_measure "
    f"+TP_DIST=FIXED +TP_SEED=1 +TP_PHASES=A +TP_PPS=2 +TP_BYPASS +TP_PROBE "
    f"-l def3_smoke_byp.log 2>&1 | "
    f"grep -E 'HB|PROBE|PWR-|PDESC-|PRD-|POUT-|PDEC|XOR|TP-WARN|TP-TIMEOUT|TB_RESULT|DRV' | head -60",
    timeout=1200)

# 3) 日志回传
for log in ("def3_smoke_byp.log", "def3_probe.log"):
    try:
        sftp.get(f"{RROOT}/sim/run_def3/{log}", os.path.join(ARCH, log))
        print(f"[SFTP] <- {log}")
    except Exception as e:  # noqa: BLE001
        print(f"[SFTP][WARN] {log}: {e}")
sftp.close()
ssh.close()
print("==== remote_def3_wave done ====")
