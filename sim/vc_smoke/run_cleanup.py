# -*- coding: utf-8 -*-
"""清理我方 B1 挂死进程（仅匹配 vcf_smoke.tcl/我方 tee，不碰并发会话进程）。"""
import io
import shlex
import sys

import paramiko

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")
HOST, USER, PW = "10.10.30.100", "songwenlong", "y"

ssh = paramiko.SSHClient()
ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
ssh.connect(HOST, username=USER, password=PW, timeout=20)

def run(cmd, timeout=120):
    print(f"\n===== $ {cmd}")
    stdin, stdout, stderr = ssh.exec_command("bash -lc " + shlex.quote(cmd), timeout=timeout)
    out = stdout.read().decode("utf-8", "replace")
    err = stderr.read().decode("utf-8", "replace")
    print(out)
    if err.strip():
        print("[STDERR]", err[:1000])
    print("[RC]", stdout.channel.recv_exit_status())
    return out, err

run("pkill -f 'vcf_smoke\\.tcl' ; pkill -f 'tee sim/vc_smoke/vcf_smoke_run_r2\\.log' ; sleep 1; "
    "ps -ef | grep -E 'vcf_smoke' | grep -v grep || echo CLEANED")
ssh.close()
