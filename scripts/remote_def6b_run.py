# -*- coding: utf-8 -*-
"""remote_def6b_run.py — DEF6B 探针补跑（编译产物已在服务器，修正相对路径 ../vcs_work）"""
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


def run(cmd, timeout=1800, show=4000):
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


GREP = ("D6P-|TP-MEAS|TESTCASE|XOR|TP-WARN|TP-TIMEOUT|TB_RESULT|HB|ERR-PULSE|====")

run(f"ls -l {RROOT}/sim/vcs_work/simv_tb_tp_measure", timeout=60, show=800)

# GCM PPS=2 短测（DEF-6 复现 + DEF6B 探针）；相对路径 ../vcs_work（run_def6b 一层深）
run(f"cd {RROOT}/sim/run_def6b && "
    f"../vcs_work/simv_tb_tp_measure +TP_DIST=FIXED +TP_SEED=1 "
    f"+TP_PHASES=A +TP_PPS=2 +TP_PROBE -l tp_def6b_probe.log > console.txt 2>&1; "
    f"echo SIM_RC=$?; grep -E '{GREP}' tp_def6b_probe.log | tail -30", timeout=1800, show=4000)

# D6P 证据直取（判别主证据）
run(f"cd {RROOT}/sim/run_def6b && "
    f"echo '== D6P-SOP =='; grep '\\[D6P-SOP\\]' tp_def6b_probe.log; "
    f"echo '== D6P-PKS =='; grep '\\[D6P-PKS\\]' tp_def6b_probe.log; "
    f"echo '== D6P-TLA =='; grep '\\[D6P-TLA\\]' tp_def6b_probe.log; "
    f"echo '== D6P-TLP =='; grep '\\[D6P-TLP\\]' tp_def6b_probe.log; "
    f"echo '== D6P-KSD =='; grep '\\[D6P-KSD\\]' tp_def6b_probe.log | head -40; "
    f"echo '== D6P-ADVZ =='; grep '\\[D6P-ADVZ\\]' tp_def6b_probe.log | head -20; "
    f"echo '== D6P-HB tail =='; grep '\\[D6P-HB\\]' tp_def6b_probe.log | tail -25; "
    f"echo '== D6P-HB around freeze =='; grep '\\[D6P-HB\\]' tp_def6b_probe.log | awk 'NR%50==0' | tail -20; "
    f"echo '== HB tail =='; grep '\\[HB\\]' tp_def6b_probe.log | tail -3", timeout=120, show=14000)

os.makedirs(ARCH, exist_ok=True)
for name in ("tp_def6b_probe.log", "console.txt"):
    try:
        sftp.get(f"{RROOT}/sim/run_def6b/{name}", os.path.join(ARCH, name))
        print(f"[SFTP] <- {name}", flush=True)
    except Exception as e:  # noqa: BLE001
        print(f"[SFTP][WARN] {name}: {e}", flush=True)

sftp.close()
ssh.close()
print("==== remote_def6b_run done ====", flush=True)
