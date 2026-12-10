# -*- coding: utf-8 -*-
"""fetch_def6b_elablog.py — 取 def6b 编译失败的 elab 错误明细（诊断用，一次性）"""
import io
import sys

import paramiko

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")
c = paramiko.SSHClient()
c.set_missing_host_key_policy(paramiko.AutoAddPolicy())
c.connect("10.10.30.100", username="songwenlong", password="y", timeout=20)
LOG = "/home/songwenlong/work/SM4_GCM/sim/vcs_work/simv_tb_tp_measure.daidir/elabcomLog/compiler.log"
_, so, _ = c.exec_command(f"grep -nE 'Error|error-' {LOG} | head -30")
print(so.read().decode("utf-8", "replace"))
_, so, _ = c.exec_command(f"grep -cE '^Error|error-' {LOG}")
print("ERR_CNT", so.read().decode())
_, so, _ = c.exec_command(f"grep -nE 'Error|error-' {LOG} | tail -10")
print(so.read().decode("utf-8", "replace"))
c.close()
