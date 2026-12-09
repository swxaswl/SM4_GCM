# -*- coding: utf-8 -*-
"""VC Formal smoke Round-1.7：读官方 FPV 模板与示例，确定命令语法。"""
import io
import shlex
import sys

import paramiko

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")
HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
ROOT = "/opt/synopsys2023/vc/vc_formal/V-2023.12-SP2"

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

run(f"cat {ROOT}/doc/vcst/VC_Formal_Docs/Tcl_Templates/fpv.tcl")
run(f"ls -R {ROOT}/doc/vcst/examples/FPV | head -60")
ssh.close()
