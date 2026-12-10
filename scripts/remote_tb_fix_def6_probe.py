# -*- coding: utf-8 -*-
"""remote_tb_fix_def6_probe.py — D-2026-12-10-1：TB 驱动缺陷修复 + DEF-6 一拍分辨探针（同编译窗口）

流程：md5 同步（tb_tp_measure.sv + DEF-3 修复 RTL 对齐）-> make 重编
      -> GCM PPS=2 短测（+TP_PROBE，DEF-6 分辨）-> byp smoke（TB 修复合并效应）
      -> 日志回传 sim/logs/20261210_tb_fix_probe/
红线：TB 判据零改动；激励修改=仅缺陷修复（重复拍消除）；RTL 零改动（仅同步既有修复）；失败 2 即停。
"""
import hashlib
import io
import os
import shlex
import sys

import paramiko

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")
HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
RROOT = "/home/songwenlong/work/SM4_GCM"
LROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
ARCH = os.path.join(LROOT, "sim", "logs", "20261210_tb_fix_probe")

ssh = paramiko.SSHClient()
ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
ssh.connect(HOST, username=USER, password=PW, timeout=20)
sftp = ssh.open_sftp()


def run(cmd, timeout=1800, show=3500):
    print(f">>> {cmd}", flush=True)
    stdin, stdout, stderr = ssh.exec_command("bash -lc " + shlex.quote(cmd), timeout=timeout)
    out = stdout.read().decode("utf-8", "replace")
    err = stderr.read().decode("utf-8", "replace")
    rc = stdout.channel.recv_exit_status()
    print(out[-show:], flush=True)
    if err.strip():
        print("[STDERR]", err[-1200:], flush=True)
    print(f"[RC] {rc}", flush=True)
    return out, err, rc


def lmd5(p):
    h = hashlib.md5()
    with open(os.path.join(LROOT, p), "rb") as f:
        h.update(f.read())
    return h.hexdigest()


os.makedirs(ARCH, exist_ok=True)
_m = ssh.exec_command(f"mkdir -p {RROOT}/tb/feature {RROOT}/sim/vcs_work/log "
                      f"{RROOT}/sim/run_def6/gcm {RROOT}/sim/run_def6/byp")
_m[1].channel.recv_exit_status()

# ---- 1) md5 同步（TB 修复 + DEF-3 既有 RTL 修复对齐，差异才上传，不改内容）----
for p in ("tb/feature/tb_tp_measure.sv", "rtl/gcm_axis_if/gcm_axis_if.sv",
          "rtl/gcm_ctl/gcm_ctl.sv", "rtl/sm4_gcm_pkg.sv"):
    stdin, stdout, _ = ssh.exec_command(f"md5sum {RROOT}/{p}")
    rm = stdout.read().decode().split()[0]
    lm = lmd5(p)
    if lm != rm:
        sftp.put(os.path.join(LROOT, p), f"{RROOT}/{p}")
        print(f"[SYNC][UPLOAD] {p} local={lm} remote={rm}", flush=True)
    else:
        print(f"[SYNC][OK] {p} md5={lm}", flush=True)

# ---- 2) 重编（失败 2 次即停）----
mk_ok = False
for attempt in (1, 2):
    out, _, _ = run(f"cd {RROOT}/sim && source /opt/tools/synopsys/env.sh 2>/dev/null; "
                    f"make flists run_analysis run_elaboration TB=tb_tp_measure 2>&1 | "
                    f"tee vcs_work/log/tb_fix_def6_make.log | tail -12; "
                    f"echo MAKE_RC=${{PIPESTATUS[0]}}", timeout=1800)
    if "MAKE_RC=0" in out:
        mk_ok = True
        print(f"[MAKE] OK attempt={attempt}", flush=True)
        break
    print(f"[MAKE][FAIL] attempt={attempt}", flush=True)
if not mk_ok:
    print("[STOP] 重编连续失败 2 ，按停滞纪律停止", flush=True)
    try:
        sftp.get(f"{RROOT}/sim/vcs_work/log/tb_fix_def6_make.log", os.path.join(ARCH, "tb_fix_def6_make.log"))
    except Exception:  # noqa: BLE001
        pass
    sftp.close()
    ssh.close()
    sys.exit(2)

GREP = ("TP-MEAS|TESTCASE|XOR|TP-WARN|TP-TIMEOUT|TB_RESULT|HB|PHASE|ERR-PULSE|DRV|====|PROBE")

# ---- 3) GCM PPS=2 测（+TP_PROBE）：DEF-6 分辨（p8=PDESC-ENC pkt7/concl + DEF6 事件）----
run(f"cd {RROOT}/sim/run_def6/gcm && "
    f"../../vcs_work/simv_tb_tp_measure +TP_DIST=FIXED +TP_SEED=1 "
    f"+TP_PHASES=A +TP_PPS=2 +TP_PROBE -l tp_gcm_pps2_probe.log > console.txt 2>&1; "
    f"echo SIM_RC=$?; grep -E '{GREP}' tp_gcm_pps2_probe.log | tail -30", timeout=1200, show=3000)

# ---- 4) byp smoke（TB 修复 + DEF-3 修复合并效应）----
run(f"cd {RROOT}/sim/run_def6/byp && "
    f"../../vcs_work/simv_tb_tp_measure +TP_DIST=FIXED +TP_SEED=1 "
    f"+TP_PHASES=A +TP_PPS=2 +TP_BYPASS -l tp_byp_smoke.log > console.txt 2>&1; "
    f"echo SIM_RC=$?; grep -E '{GREP}' tp_byp_smoke.log | tail -25; "
    f"echo XOR_FAIL_CNT=$(grep -c 'XOR-FAIL' tp_byp_smoke.log); "
    f"echo DEC_DONE_LAST=$(grep '\\[HB\\]' tp_byp_smoke.log | tail -1)", timeout=1200, show=3000)

# ---- 5) DEF-6 分辨证据直取（p8 关注点）----
run(f"cd {RROOT}/sim/run_def6/gcm && "
    f"echo '== PDESC-ENC (all) =='; grep '\\[PDESC-ENC\\]' def3_probe.log; "
    f"echo '== DEF6-DESC =='; grep '\\[DEF6-DESC\\]' def3_probe.log; "
    f"echo '== DEF6-E2 =='; grep '\\[DEF6-E2\\]' def3_probe.log | tail -10; "
    f"echo '== DEF6-DEQ =='; grep '\\[DEF6-DEQ\\]' def3_probe.log | tail -10; "
    f"echo '== DEF6-DISC =='; grep '\\[DEF6-DISC\\]' def3_probe.log | tail -10; "
    f"echo '== PWR-ENC TLAST =='; grep '\\[PWR-ENC\\] pkt=7' def3_probe.log; "
    f"echo '== PDEC tail =='; grep '\\[PDEC\\]' def3_probe.log | tail -3; "
    f"echo '== POUT-ENC =='; grep '\\[POUT-ENC\\]' def3_probe.log | tail -6", timeout=120, show=6000)

# ---- 6) 日志回传 ----
fetch = [("gcm/tp_gcm_pps2_probe.log", "tp_gcm_pps2_probe.log"),
         ("gcm/def3_probe.log", "def3_probe_gcm.log"),
         ("gcm/console.txt", "console_gcm.txt"),
         ("byp/tp_byp_smoke.log", "tp_byp_smoke.log"),
         ("byp/console.txt", "console_byp.txt")]
for rel, name in fetch:
    try:
        sftp.get(f"{RROOT}/sim/run_def6/{rel}", os.path.join(ARCH, name))
        print(f"[SFTP] <- {rel}", flush=True)
    except Exception as e:  # noqa: BLE001
        print(f"[SFTP][WARN] {rel}: {e}", flush=True)
try:
    sftp.get(f"{RROOT}/sim/vcs_work/log/tb_fix_def6_make.log", os.path.join(ARCH, "tb_fix_def6_make.log"))
except Exception as e:  # noqa: BLE001
    print(f"[SFTP][WARN] make.log: {e}", flush=True)

sftp.close()
ssh.close()
print("==== remote_tb_fix_def6_probe done ====", flush=True)