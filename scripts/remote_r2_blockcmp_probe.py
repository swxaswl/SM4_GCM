# -*- coding: utf-8 -*-
"""remote_r2_blockcmp_probe.py — R2 GHASH 块流三方对拍（D-2026-12-10-17）

只读 RTL + TB 探针（+TP_PROBE 新增 [GBLK]/[COUT] 逐块 dump）：
  [GBLK] side=E/D：u_ghash_enc/dec 入块流（AAD/数据块 + 长度块 w_len_blk）+ J0/E_K(J0)
  [COUT]：ENC 输出拍（= capA 捕获源 = DEC 回放输入）
步骤：仿真前查 pgrep simv（有仿真在跑则等 urt2.flag）-> md5 同步 tb_tp_measure.sv
      （RTL 读仅记录 md5）-> make flists run_analysis run_elaboration ->
      GCM PPS=2 +TP_PHASES=AB +TP_PROBE -> 回传 sim/logs/20261210_r2_blockcmp/。
"""
import io
import os
import shlex
import sys
import time

import paramiko

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")
HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
RROOT = "/home/songwenlong/work/SM4_GCM"
LROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
ARCH = os.path.join(LROOT, "sim", "logs", "20261210_r2_blockcmp")

SYNC = [("tb/feature/tb_tp_measure.sv", "tb/feature/tb_tp_measure.sv")]
RTL_RECORD = [
    "rtl/ghash_core/ghash_core.sv",
    "rtl/gcm_ctl/gcm_ctl.sv",
    "rtl/gcm_ctr/gcm_ctr.sv",
    "rtl/gcm_axis_if/gcm_axis_if.sv",
    "rtl/sm4_gcm_top/sm4_gcm_top.sv",
]

ssh = paramiko.SSHClient()
ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
ssh.connect(HOST, username=USER, password=PW, timeout=20)
sftp = ssh.open_sftp()


def run(cmd, timeout=1800, quiet_tail=6000):
    print(f">>> {cmd}")
    stdin, stdout, stderr = ssh.exec_command("bash -lc " + shlex.quote(cmd), timeout=timeout)
    out = stdout.read().decode("utf-8", "replace")
    err = stderr.read().decode("utf-8", "replace")
    if quiet_tail:
        print(out[-quiet_tail:])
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
run(f"mkdir -p {RROOT}/tb/feature {RROOT}/sim/vcs_work/log", quiet_tail=0)

# 0) 重链冲突门：pgrep simv 有仿真在跑 -> 等 urt2.flag（每 30s 轮询，10min 无 flag 即停）
for i in range(21):
    o, _ = run("pgrep -af 'simv' || true", quiet_tail=0)
    lines = [l for l in o.strip().splitlines() if l.strip()]
    if not lines:
        print("[GATE] no simv running")
        break
    print(f"[GATE] simv running: {lines[:3]}")
    o2, _ = run(f"ls {RROOT}/sim/vcs_work/log/urt2.flag 2>/dev/null || true", quiet_tail=0)
    if o2.strip():
        print(f"[GATE] urt2.flag seen -> proceed: {o2.strip()}")
        break
    if i == 20:
        print("[GATE][FAIL] simv running 10min without urt2.flag -> 停（防重链冲突）")
        sys.exit(3)
    print("[GATE] waiting urt2.flag ... 30s")
    time.sleep(30)

# 0b) RTL 只读校验（仅记录 md5，不上传；gcm_ctl 能含小豪 R1 行中改动，不作中断判据）
import json

rtl_md5 = {}
for rrel in RTL_RECORD:
    lpath = os.path.join(LROOT, rrel.replace("/", os.sep))
    loc = md5(lpath) if os.path.exists(lpath) else "MISSING"
    _, o, _ = ssh.exec_command(f"md5sum {RROOT}/{rrel} 2>/dev/null | cut -d' ' -f1", timeout=30)
    rem = o.read().decode().strip() or "MISSING"
    rtl_md5[rrel] = {"local": loc, "remote": rem}
    tag = "OK" if loc == rem else "DIFF"
    print(f"[RTL-{tag}] {rrel} local={loc[:8]} remote={rem[:8]}")
with open(os.path.join(ARCH, "rtl_md5.json"), "w", encoding="utf-8") as f:
    json.dump(rtl_md5, f, indent=1)

# 0c) TB 针同步（本地已加 [GBLK] 块流 / [COUT] capA 源 dump）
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

# 1) 编译全链
run(f"cd {RROOT}/sim && source /opt/tools/synopsys/env.sh 2>/dev/null; "
    f"make flists run_analysis run_elaboration TB=tb_tp_measure 2>&1 | tail -30", timeout=2400)

# 2) GCM PPS=2 短测（与 E4 三分同激励）：TP_PHASES=AB +TP_PROBE
run(f"cd {RROOT}/sim && rm -f def3_probe.log && "
    f"./vcs_work/simv_tb_tp_measure +TP_DIST=FIXED +TP_SEED=1 "
    f"+TP_PHASES=AB +TP_PPS=2 +TP_PROBE -l vcs_work/log/r2_blockcmp.log 2>&1 | "
    f"grep -E 'TB_TP_MEASURE|PHASE|TP-MEAS|XOR|dec_done|TP-TIMEOUT|TP-SUMMARY|TB_RESULT|ERR-PULSE|Error' | tail -40",
    timeout=1200)

# 3) 回传（含 [AXI-WR] 实录 run log + 块流探针）
for rrel, lrel in [("sim/vcs_work/log/r2_blockcmp.log", "r2_blockcmp.log"),
                   ("sim/def3_probe.log", "r2_blockcmp_probe.log")]:
    try:
        sftp.get(f"{RROOT}/{rrel}", os.path.join(ARCH, lrel))
        print(f"[SFTP] <- {rrel}")
    except Exception as e:  # noqa: BLE001
        print(f"[SFTP][WARN] {rrel}: {e}")

# 4) 速核对探针计数
run(f"grep -c '\\[GBLK\\] side=E' {RROOT}/sim/def3_probe.log; "
    f"grep -c '\\[GBLK\\] side=D' {RROOT}/sim/def3_probe.log; "
    f"grep -c '\\[COUT\\]' {RROOT}/sim/def3_probe.log; "
    f"grep '\\[GBLK\\].*kind=J0\\|\\[GBLK\\].*kind=EJ0' {RROOT}/sim/def3_probe.log | head -8", timeout=120)

sftp.close()
ssh.close()
print("==== r2_blockcmp_probe done ====")