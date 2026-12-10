# -*- coding: utf-8 -*-
"""remote_dec_fix.py — DEC 零输出 TB 侧修复前后 E3 闭证 smoke（案 B〔D-2026-12-10-5〕）

用法：python remote_dec_fix.py <TAG>   （TAG=pre / post）
步骤：md5 记录 RTL 状态 -> 上传 tb/feature/tb_tp_measure.sv -> make 编译
      -> GCM DEC smoke（+TP_PHASES=A +TP_PPS=2 +TP_PROBE）-> 日志回传本目录。
红线：仅改 tb/；判据/期望值/XOR 零改动；RTL 只读不上传。
"""
import io
import os
import shlex
import sys

import paramiko

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")
TAG = sys.argv[1] if len(sys.argv) > 1 else "run"
HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
RROOT = "/home/songwenlong/work/SM4_GCM"
LROOT = r"D:\DeepSeekWork\SM4_GCM"
ARCH = os.path.join(LROOT, "sim", "logs", "20261210_dec_fix")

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

# 0) RTL 状态 md5（只读记录；小刘改 gcm_ctl.sv 发风险留证）
for f in ("rtl/gcm_ctl/gcm_ctl.sv", "rtl/gcm_axis_if/gcm_axis_if.sv", "rtl/sm4_gcm_top/sm4_gcm_top.sv"):
    run(f"md5sum {RROOT}/{f}")
import hashlib  # noqa: E402
for f in ("rtl/gcm_ctl/gcm_ctl.sv", "rtl/gcm_axis_if/gcm_axis_if.sv", "rtl/sm4_gcm_top/sm4_gcm_top.sv"):
    h = hashlib.md5(open(os.path.join(LROOT, f.replace("/", os.sep)), "rb").read()).hexdigest()
    print(f"[LOCAL-MD5] {f} {h}")

# 1) 上传 TB（仅 tb/）
_ = ssh.exec_command(f"mkdir -p {RROOT}/tb/feature {RROOT}/sim/vcs_work/log")
_[1].channel.recv_exit_status()
sftp = ssh.open_sftp()
sftp.put(os.path.join(LROOT, "tb", "feature", "tb_tp_measure.sv"),
         f"{RROOT}/tb/feature/tb_tp_measure.sv")
print("[SFTP] tb_tp_measure.sv uploaded")

# 2) 编译
run(f"cd {RROOT}/sim && source /opt/tools/synopsys/env.sh 2>/dev/null; "
    f"make flists run_analysis run_elaboration TB=tb_tp_measure 2>&1 | tail -25", timeout=1800)

# 3) GCM DEC smoke（短测）+ E3 探针
log = f"vcs_work/log/dec_fix_{TAG}.log"
run(f"cd {RROOT}/sim && ./vcs_work/simv_tb_tp_measure +TP_DIST=FIXED +TP_SEED=1 "
    f"+TP_PHASES=A +TP_PPS=2 +TP_PROBE -l {log} 2>&1 | "
    f"grep -E 'E3-DEC|XOR|TP-WARN|TP-TIMEOUT|TB_RESULT|ERR-PULSE|DRV|====|HB' | tail -40",
    timeout=2400)
run(f"cp {RROOT}/sim/def3_probe.log {RROOT}/sim/vcs_work/log/dec_fix_{TAG}_probe.log 2>/dev/null; "
    f"grep -c '\\[E3-DEC\\]' {RROOT}/sim/vcs_work/log/dec_fix_{TAG}_probe.log; "
    f"grep -m 8 '\\[E3-DEC\\]' {RROOT}/sim/vcs_work/log/dec_fix_{TAG}_probe.log; "
    f"grep -E 'E3-DEC|dec_done' {RROOT}/sim/{log} | tail -10")

# 4) 日志回传
for log in (f"vcs_work/log/dec_fix_{TAG}.log", f"vcs_work/log/dec_fix_{TAG}_probe.log"):
    try:
        sftp.get(f"{RROOT}/sim/{log}", os.path.join(ARCH, os.path.basename(log)))
        print(f"[SFTP] <- {log}")
    except Exception as e:  # noqa: BLE001
        print(f"[SFTP][WARN] {log}: {e}")
sftp.close()
ssh.close()
print(f"==== remote_dec_fix {TAG} done ====")