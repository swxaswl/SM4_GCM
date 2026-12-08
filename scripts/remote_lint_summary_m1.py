# -*- coding: utf-8 -*-
"""M1 lint 警告分类统计（远程）"""
import paramiko

ssh = paramiko.SSHClient()
ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
ssh.connect("10.10.30.100", username="songwenlong", password="y", timeout=20)
cmd = (
    "grep -o '%Warning-[A-Z]*' /home/songwenlong/work/SM4_GCM/sim/vlogan_m1/lint_m1.log "
    "| sort | uniq -c; echo ---VLOGAN_WARN---; "
    "grep -c '^Warning' /home/songwenlong/work/SM4_GCM/sim/vlogan_m1/vlogan_m1.log; "
    "echo ---UNDRIVEN---; grep -c 'Warning-UNDRIVEN' /home/songwenlong/work/SM4_GCM/sim/vlogan_m1/lint_m1.log; "
    "echo ---UNUSED---; grep -c 'Warning-UNUSED' /home/songwenlong/work/SM4_GCM/sim/vlogan_m1/lint_m1.log"
)
_, so, se = ssh.exec_command(cmd, timeout=60)
print(so.read().decode("utf-8", "replace"))
print(se.read().decode("utf-8", "replace"))
ssh.close()
