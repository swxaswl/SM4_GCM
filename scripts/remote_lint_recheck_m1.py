# -*- coding: utf-8 -*-
"""M1 lint 复核（远程）：exit=1 原因 + 全量尾部"""
import paramiko

ssh = paramiko.SSHClient()
ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
ssh.connect("10.10.30.100", username="songwenlong", password="y", timeout=20)
cmd = (
    "grep -E '%(Error|Warning)' /home/songwenlong/work/SM4_GCM/sim/vlogan_m1/lint_m1.log | head -20; "
    "echo ---TAIL---; tail -15 /home/songwenlong/work/SM4_GCM/sim/vlogan_m1/lint_m1.log"
)
_, so, se = ssh.exec_command(cmd, timeout=60)
print(so.read().decode("utf-8", "replace"))
print(se.read().decode("utf-8", "replace"))
ssh.close()
