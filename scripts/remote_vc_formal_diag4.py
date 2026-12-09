# -*- coding: utf-8 -*-
"""remote_vc_formal_diag4.py — 'Unable to add VP' 根因：pre_run_settings.log / tw.dbg / 主机名解析 / rsh。"""
import sys
import paramiko

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
RSMOKE = "/home/songwenlong/work/SM4_GCM/sim/vc_smoke"
TW = f"{RSMOKE}/vcst_rtdb/.internal/formal/fpId0/tw"

CMDS = [
    f"echo =====pre_run_settings.log; cat {TW}/pre_run_settings.log 2>/dev/null | tail -n 40; "
    f"echo =====tw.dbg; cat {TW}/tw.dbg 2>/dev/null | tail -n 60",
    f"echo =====host; hostname; hostname -f 2>/dev/null; getent hosts $(hostname); "
    f"echo =====spawn_tools; which rsh ssh remsh 2>/dev/null; "
    f"echo =====mem; free -g | head -n 3; df -h /home/songwenlong/work | tail -n 1; "
    f"echo =====ulimit; ulimit -a | head -n 12",
    f"zcat {TW}/msg.txt.gz 2>/dev/null | strings | tail -n 60",
]

c = paramiko.SSHClient()
c.set_missing_host_key_policy(paramiko.AutoAddPolicy())
c.connect(HOST, username=USER, password=PW, timeout=15)
for cmd in CMDS:
    print(f"[CMD] {cmd[:120]}...", flush=True)
    _, out, err = c.exec_command(cmd, timeout=120)
    print(out.read().decode("utf-8", "replace"), flush=True)
    e = err.read().decode("utf-8", "replace")
    if e.strip():
        print("[STDERR]", e, flush=True)
c.close()
