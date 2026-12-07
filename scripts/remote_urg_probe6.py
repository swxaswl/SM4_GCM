# -*- coding: utf-8 -*-
"""urg 选项核对：urg1 -help 中 report 相关选项"""
import paramiko

ssh = paramiko.SSHClient()
ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
ssh.connect("10.10.30.100", username="songwenlong", password="y", timeout=20)
cmd = ("bash -lc 'export VCS_HOME=/opt/synopsys2023/vcs/vcs/V-2023.12-SP1; "
       "export LD_LIBRARY_PATH=$VCS_HOME/linux64/lib:$LD_LIBRARY_PATH; "
       "$VCS_HOME/linux64/bin/urg1 -help 2>&1 | grep -iE \"report|format|dir\" | head -20'")
_, o, e = ssh.exec_command(cmd, timeout=60)
print(o.read().decode("utf-8", "replace"))
err = e.read().decode("utf-8", "replace")
if err.strip():
    print("[STDERR]", err[:500])
ssh.close()
