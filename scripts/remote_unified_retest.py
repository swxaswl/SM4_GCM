# -*- coding: utf-8 -*-
"""remote_unified_retest.py — 统一复测（D-2026-12-10-13 经理兜底直跑，agent 故障期）

步骤：md5 同步（gcm_ctl/ghash_core/gcm_axis_if/tb_tp_measure）-> make 重编
      -> GCM 短测（PPS=2 +TP_PROBE：DEF-6/E4 判据）-> 性能出数（FIXED/RANDOM PPS=300）
      -> byp smoke（XOR）-> 日志回传 sim/logs/20261210_unified_retest/
口径：判据零改动；数值如实。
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
ARCH = os.path.join(LROOT, "sim", "logs", "20261210_unified_retest")

SYNC = [
    ("rtl/gcm_ctl/gcm_ctl.sv", "rtl/gcm_ctl/gcm_ctl.sv"),
    ("rtl/ghash_core/ghash_core.sv", "rtl/ghash_core/ghash_core.sv"),
    ("rtl/gcm_axis_if/gcm_axis_if.sv", "rtl/gcm_axis_if/gcm_axis_if.sv"),
    ("tb/feature/tb_tp_measure.sv", "tb/feature/tb_tp_measure.sv"),
]

ssh = paramiko.SSHClient()
ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
ssh.connect(HOST, username=USER, password=PW, timeout=20)
sftp = ssh.open_sftp()


def run(cmd, timeout=1800):
    print(f">>> {cmd}")
    stdin, stdout, stderr = ssh.exec_command("bash -lc " + shlex.quote(cmd), timeout=timeout)
    out = stdout.read().decode("utf-8", "replace")
    err = stderr.read().decode("utf-8", "replace")
    print(out[-4500:])
    if err.strip():
        print("[STDERR]", err[-800:])
    return out, err


import hashlib


def md5(path):
    h = hashlib.md5()
    with open(path, "rb") as f:
        h.update(f.read())
    return h.hexdigest()


os.makedirs(ARCH, exist_ok=True)
run(f"mkdir -p {RROOT}/tb/feature {RROOT}/sim/vcs_work/log")

# 0) md5 同步上传
for lrel, rrel in SYNC:
    lpath = os.path.join(LROOT, lrel.replace("/", os.sep))
    loc = md5(lpath)
    _, o, _ = ssh.exec_command(f"md5sum {RROOT}/{rrel} 2>/dev/null | cut -d' ' -f1", timeout=30)
    rem = o.read().decode().strip()
    if loc != rem:
        sftp.put(lpath, f"{RROOT}/{rrel}")
        print(f"[SFTP] -> {rrel} (local {loc[:8]} != remote {rem[:8] or 'MISSING'})")
    else:
        print(f"[SYNC] {rrel} same ({loc[:8]})")

# 1) 重编
run(f"cd {RROOT}/sim && source /opt/tools/synopsys/env.sh 2>/dev/null; "
    f"make flists run_analysis run_elaboration TB=tb_tp_measure 2>&1 | tail -20", timeout=1800)

# 2) GCM 短测（DEF-6：8 入 8 出 / E4：dec_done、[DEC-E4]、滞留）
run(f"cd {RROOT}/sim && ./vcs_work/simv_tb_tp_measure +TP_DIST=FIXED +TP_SEED=1 "
    f"+TP_PHASES=ABCVD +TP_PPS=2 +TP_PROBE -l vcs_work/log/urt_gcm_short.log 2>&1 | "
    f"grep -E 'HB|TP-MEAS|DEF6|DEC-E|DEC-SOP|DDESC|DDISC|XOR|TP-WARN|TP-TIMEOUT|TB_RESULT|ERR-PULSE|DRV|dec_done' | tail -50",
    timeout=900)

# 3) 性能出数：FIXED/RANDOM × PPS=300（超窗则 PPS=2 结果并存）
logs = ["vcs_work/log/urt_gcm_short.log"]
for dist in ("FIXED", "RANDOM"):
    for pps in ("300", "2"):
        log = f"vcs_work/log/urt_{dist}_pps{pps}.log"
        run(f"cd {RROOT}/sim && ./vcs_work/simv_tb_tp_measure +TP_DIST={dist} +TP_SEED=1 "
            f"+TP_PHASES=ABCVD +TP_PPS={pps} -l {log} 2>&1 | "
            f"grep -E 'TP-MEAS|Gbps|TP-SUMMARY|XOR|TP-TIMEOUT|TB_RESULT|FD-CONSIST' | tail -25",
            timeout=2400)
        logs.append(log)

# 4) byp smoke（XOR + dec_done）
log = "vcs_work/log/urt_byp_smoke.log"
run(f"cd {RROOT}/sim && ./vcs_work/simv_tb_tp_measure +TP_DIST=FIXED +TP_SEED=1 "
    f"+TP_PHASES=AB +TP_PPS=2 +TP_BYPASS +TP_PROBE -l {log} 2>&1 | "
    f"grep -E 'XOR|dec_done|DEF6|TB_RESULT|TP-TIMEOUT|DRV' | tail -30",
    timeout=900)
logs.append(log)

# 5) 回传
for log in logs:
    try:
        sftp.get(f"{RROOT}/sim/{log}", os.path.join(ARCH, os.path.basename(log)))
        print(f"[SFTP] <- {log}")
    except Exception as e:  # noqa: BLE001
        print(f"[SFTP][WARN] {log}: {e}")
sftp.close()
ssh.close()
print("==== unified_retest done ====")
