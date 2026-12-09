# -*- coding: utf-8 -*-
"""一次性远端日志探针：打印指定命令输出。"""
import io
import shlex
import sys

import paramiko

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")
HOST, USER, PW = "10.10.30.100", "songwenlong", "y"

cmd = sys.argv[1] if len(sys.argv) > 1 else "echo hello"
ssh = paramiko.SSHClient()
ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
ssh.connect(HOST, username=USER, password=PW, timeout=20)
script = f"source /opt/tools/synopsys/env.sh 2>/dev/null; {cmd}"
stdin, stdout, stderr = ssh.exec_command("bash -lc " + shlex.quote(script), timeout=300)
print(stdout.read().decode("utf-8", "replace"))
err = stderr.read().decode("utf-8", "replace")
if err.strip():
    print("[STDERR]", err)
ssh.close()
