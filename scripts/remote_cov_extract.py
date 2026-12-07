# -*- coding: utf-8 -*-
"""覆盖率数值提取 + urg 文本报告正确回传（保留子目录结构）"""
import os
import paramiko

sys_stdout = __import__("sys").stdout
sys_stdout.reconfigure(encoding="utf-8", errors="replace")

HOST = "10.10.30.100"
USER = "songwenlong"
PW = "y"
BASE = "/home/songwenlong/work/SM4_GCM"
LOCAL_ROOT = r"D:\DeepSeekWork\SM4_GCM"
LOGDIR = "logs/20261207_tb_unit_gcm_ctr"

ssh = paramiko.SSHClient()
ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
ssh.connect(HOST, username=USER, password=PW, timeout=20)

# 1) 覆盖率数值摘要（dashboard.txt 的 SCORE 行 + modlist 概况）
cmd = ("bash -lc 'cd %s/sim/%s/urg_report 2>/dev/null || cd %s/sim/vcs_work/log/urg_tb_unit_gcm_ctr; "
       "echo ===DASHBOARD_SCORES===; grep -iE \"SCORE|TOTAL\" dashboard.txt | head -20; "
       "echo ===MODLIST===; head -20 modlist.txt 2>/dev/null; "
       "echo ===HIER_GCM_CTR===; grep -iE \"gcm_ctr|SCORE\" hierarchy.txt | head -10'") % (BASE, LOGDIR, BASE)
_, o, e = ssh.exec_command(cmd, timeout=60)
print(o.read().decode("utf-8", "replace"))
if e.read().decode("utf-8", "replace").strip():
    pass

# 2) 正确回传文本报告（保留相对路径）
sftp = ssh.open_sftp()
remote_base = BASE + "/sim/vcs_work/log/urg_tb_unit_gcm_ctr"
local_base = os.path.join(LOCAL_ROOT, "sim", LOGDIR, "urg_report")
os.makedirs(local_base, exist_ok=True)


def pull_dir(rem, loc):
    for entry in sftp.listdir_attr(rem):
        rpath = rem + "/" + entry.filename
        lpath = os.path.join(loc, entry.filename)
        import stat as st
        if st.S_ISDIR(entry.st_mode):
            os.makedirs(lpath, exist_ok=True)
            pull_dir(rpath, lpath)
        elif entry.filename.endswith(".txt") or entry.filename.endswith(".xml"):
            sftp.get(rpath, lpath)
            print("[PULL]", rpath)


pull_dir(remote_base, local_base)
sftp.close()
ssh.close()
