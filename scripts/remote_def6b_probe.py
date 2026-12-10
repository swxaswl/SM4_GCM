# -*- coding: utf-8 -*-
"""remote_def6b_probe.py — D-2026-12-10-6 事1：DEF6B 判别探针（gcm_ctl.sv 内 `ifdef 打点）

流程：md5 同步（仅 rtl/gcm_ctl/gcm_ctl.sv，不动 tb/）
      -> make DEFINES=DEF6B_PROBE 重编 -> GCM PPS=2 短测复现 DEF-6
      -> D6P 证据直取 -> 日志回传 sim/logs/20261210_def6b_probe/
红线：仅 gcm_ctl.sv（+DEF6B_PROBE 临时打点，定案后删除）；TB 零改动；失败 2 次即停。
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
ARCH = os.path.join(LROOT, "sim", "logs", "20261210_def6b_probe")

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
_m = ssh.exec_command(f"mkdir -p {RROOT}/sim/vcs_work/log {RROOT}/sim/run_def6b")
_m[1].channel.recv_exit_status()

# ---- 1) md5 同步：仅 gcm_ctl.sv（含 DEF6B_PROBE 打点）----
p = "rtl/gcm_ctl/gcm_ctl.sv"
stdin, stdout, _ = ssh.exec_command(f"md5sum {RROOT}/{p}")
rm = stdout.read().decode().split()[0]
lm = lmd5(p)
if lm != rm:
    sftp.put(os.path.join(LROOT, p), f"{RROOT}/{p}")
    print(f"[SYNC][UPLOAD] {p} local={lm} remote={rm}", flush=True)
else:
    print(f"[SYNC][OK] {p} md5={lm}", flush=True)

# ---- 2) 重编（DEF6B_PROBE 打点使能；失败 2 次即停）----
mk_ok = False
for attempt in (1, 2):
    out, _, _ = run(f"cd {RROOT}/sim && source /opt/tools/synopsys/env.sh 2>/dev/null; "
                    f"make flists run_analysis run_elaboration TB=tb_tp_measure DEFINES=DEF6B_PROBE 2>&1 | "
                    f"tee vcs_work/log/def6b_make.log | tail -12; "
                    f"echo MAKE_RC=${{PIPESTATUS[0]}}", timeout=1800)
    if "MAKE_RC=0" in out:
        mk_ok = True
        print(f"[MAKE] OK attempt={attempt}", flush=True)
        break
    print(f"[MAKE][FAIL] attempt={attempt}", flush=True)
if not mk_ok:
    print("[STOP] 重编连续失败 2 次，按停滞纪律停止", flush=True)
    try:
        sftp.get(f"{RROOT}/sim/vcs_work/log/def6b_make.log", os.path.join(ARCH, "def6b_make.log"))
    except Exception:  # noqa: BLE001
        pass
    sftp.close()
    ssh.close()
    sys.exit(2)

GREP = ("D6P-|TP-MEAS|TESTCASE|XOR|TP-WARN|TP-TIMEOUT|TB_RESULT|HB|ERR-PULSE|====")

# ---- 3) GCM PPS=2 短测（DEF-6 复现 + DEF6B 探针）----
run(f"cd {RROOT}/sim/run_def6b && "
    f"../../vcs_work/simv_tb_tp_measure +TP_DIST=FIXED +TP_SEED=1 "
    f"+TP_PHASES=A +TP_PPS=2 +TP_PROBE -l tp_def6b_probe.log > console.txt 2>&1; "
    f"echo SIM_RC=$?; grep -E '{GREP}' tp_def6b_probe.log | tail -40", timeout=1800, show=4000)

# ---- 4) D6P 证据直取（判别主证据）----
run(f"cd {RROOT}/sim/run_def6b && "
    f"echo '== D6P-SOP =='; grep '\\[D6P-SOP\\]' tp_def6b_probe.log; "
    f"echo '== D6P-PKS =='; grep '\\[D6P-PKS\\]' tp_def6b_probe.log; "
    f"echo '== D6P-TLA =='; grep '\\[D6P-TLA\\]' tp_def6b_probe.log; "
    f"echo '== D6P-TLP =='; grep '\\[D6P-TLP\\]' tp_def6b_probe.log; "
    f"echo '== D6P-KSD =='; grep '\\[D6P-KSD\\]' tp_def6b_probe.log | head -40; "
    f"echo '== D6P-ADVZ =='; grep '\\[D6P-ADVZ\\]' tp_def6b_probe.log | head -20; "
    f"echo '== D6P-HB tail =='; grep '\\[D6P-HB\\]' tp_def6b_probe.log | tail -25; "
    f"echo '== HB tail =='; grep '\\[HB\\]' tp_def6b_probe.log | tail -3", timeout=120, show=12000)

# ---- 5) 日志回传 ----
for name in ("tp_def6b_probe.log", "console.txt"):
    try:
        sftp.get(f"{RROOT}/sim/run_def6b/{name}", os.path.join(ARCH, name))
        print(f"[SFTP] <- {name}", flush=True)
    except Exception as e:  # noqa: BLE001
        print(f"[SFTP][WARN] {name}: {e}", flush=True)
try:
    sftp.get(f"{RROOT}/sim/vcs_work/log/def6b_make.log", os.path.join(ARCH, "def6b_make.log"))
except Exception as e:  # noqa: BLE001
    print(f"[SFTP][WARN] make.log: {e}", flush=True)

sftp.close()
ssh.close()
print("==== remote_def6b_probe done ====", flush=True)
