# -*- coding: utf-8 -*-
"""remote_e4_bisect_probe.py — D-2026-12-10-15 E4 全失配二分（只读定位 + TB 对拍探针）

步骤：md5 同步 tb_tp_measure.sv（RTL 仅 md5 校验不改）-> make flists run_analysis
      run_elaboration 全链（D-10-14 教训：vlogan 单跑漏 ICPD）-> GCM PPS=2 短测
      +TP_PHASES=AB（B 需 A 捕获 capA）+TP_PROBE -> 回传 def3_probe.log/e4_bisect.log
      到 sim/logs/20261210_e4_bisect/。
红线：TB 打点仅观测零行为改动；RTL 零改动。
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
ARCH = os.path.join(LROOT, "sim", "logs", "20261210_e4_bisect")

SYNC = [
    ("tb/feature/tb_tp_measure.sv", "tb/feature/tb_tp_measure.sv"),
]
# RTL 仅校验（零改动红线）：不一致则停，不上传
CHECK_ONLY = [
    "rtl/ghash_core/ghash_core.sv",
    "rtl/gcm_ctl/gcm_ctl.sv",
    "rtl/gcm_axis_if/gcm_axis_if.sv",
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
    print(out[-6000:])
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

# 0) RTL 一致性校验（零改动红线）
for rrel in CHECK_ONLY:
    lpath = os.path.join(LROOT, rrel.replace("/", os.sep))
    loc = md5(lpath)
    _, o, _ = ssh.exec_command(f"md5sum {RROOT}/{rrel} 2>/dev/null | cut -d' ' -f1", timeout=30)
    rem = o.read().decode().strip()
    if loc != rem:
        print(f"[RTL-MISMATCH] {rrel} local={loc[:8]} remote={rem[:8] or 'MISSING'} -> 停，不上传")
        sys.exit(2)
    print(f"[RTL-OK] {rrel} ({loc[:8]})")

# 0b) TB 探针同步（本地已加 [CTAG]/[CCALC]/[CEXP] 对拍探针）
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

# 1) 编译全链（flists + run_analysis + run_elaboration，D-10-14 教训）
run(f"cd {RROOT}/sim && source /opt/tools/synopsys/env.sh 2>/dev/null; "
    f"make flists run_analysis run_elaboration TB=tb_tp_measure 2>&1 | tail -25", timeout=2400)

# 2) GCM PPS=2 短测：TP_PHASES=AB（B=DEC 回放，依赖 A 捕获）+TP_PROBE
run(f"cd {RROOT}/sim && rm -f def3_probe.log && "
    f"./vcs_work/simv_tb_tp_measure +TP_DIST=FIXED +TP_SEED=1 "
    f"+TP_PHASES=AB +TP_PPS=2 +TP_PROBE -l vcs_work/log/e4_bisect.log 2>&1 | "
    f"grep -E 'TB_TP_MEASURE|PHASE|TP-MEAS|XOR|dec_done|TP-TIMEOUT|TP-SUMMARY|TB_RESULT|ERR-PULSE|Error' | tail -40",
    timeout=900)

# 3) 回传
for rrel, lrel in [("sim/vcs_work/log/e4_bisect.log", "e4_bisect.log"),
                   ("sim/def3_probe.log", "def3_probe.log")]:
    try:
        sftp.get(f"{RROOT}/{rrel}", os.path.join(ARCH, lrel))
        print(f"[SFTP] <- {rrel}")
    except Exception as e:  # noqa: BLE001
        print(f"[SFTP][WARN] {rrel}: {e}")

# 4) [CTAG] 表直读（裁决二分）
run(f"grep -E '\\[CTAG\\]|\\[CCALC\\]|\\[CEXP\\]' {RROOT}/sim/def3_probe.log | head -80", timeout=60)

sftp.close()
ssh.close()
print("==== e4_bisect_probe done ====")
