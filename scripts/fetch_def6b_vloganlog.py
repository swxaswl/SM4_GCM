# -*- coding: utf-8 -*-
"""fetch_def6b_vloganlog.py — 取 def6b vlogan 分析日志（诊断 sm4_gcm_top 视图缺失）"""
import io
import sys

import paramiko

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")
c = paramiko.SSHClient()
c.set_missing_host_key_policy(paramiko.AutoAddPolicy())
c.connect("10.10.30.100", username="songwenlong", password="y", timeout=20)
R = "/home/songwenlong/work/SM4_GCM/sim"
for cmd in (
    f"grep -nE 'gcm_ctl|Error|error|Warning' {R}/vcs_work/log/def6b_make.log | head -40",
    f"ls -t {R}/vcs_work/*.log {R}/vcs_work/log/ 2>/dev/null | head -20",
    f"ls -t {R}/vcs_work/log 2>/dev/null | head",
    f"find {R}/vcs_work -name 'vlogan*' -newer {R}/vcs_work/log/def6b_make.log -o -name 'vlogan*.log' 2>/dev/null | head",
    f"tail -30 {R}/vcs_work/log/def6b_make.log",
):
    _, so, _ = c.exec_command(cmd)
    print(">>>", cmd)
    print(so.read().decode("utf-8", "replace"))
c.close()
