# -*- coding: utf-8 -*-
"""VC Formal smoke Round-1.8：看示例 run.tcl + fml_max_time/bounded 用法。"""
import io
import shlex
import sys

import paramiko

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")
HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
ROOT = "/opt/synopsys2023/vc/vc_formal/V-2023.12-SP2/doc/vcst/examples/FPV"

ssh = paramiko.SSHClient()
ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
ssh.connect(HOST, username=USER, password=PW, timeout=20)

def run(cmd, timeout=300):
    print(f"\n===== $ {cmd}")
    stdin, stdout, stderr = ssh.exec_command("bash -lc " + shlex.quote(cmd), timeout=timeout)
    out = stdout.read().decode("utf-8", "replace")
    err = stderr.read().decode("utf-8", "replace")
    print(out)
    if err.strip():
        print("[STDERR]", err[:1500])
    print("[RC]", stdout.channel.recv_exit_status())
    return out, err

run(f"find {ROOT}/FPV -name 'run.tcl' | head -5")
run(f"cat $(find {ROOT}/FPV -name 'run.tcl' | head -1)")
run(f"grep -rh 'fml_max_time\\|fml_max_depth\\|bounded\\|bmc' {ROOT} --include='*.tcl' | sort -u | head -30")
ssh.close()
