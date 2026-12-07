# -*- coding: utf-8 -*-
"""urg 修复尝试：urg1 直调绕过损坏包装脚本 + vdb 结构确认"""
import paramiko

ssh = paramiko.SSHClient()
ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
ssh.connect("10.10.30.100", username="songwenlong", password="y", timeout=20)

cmds = [
    # vdb 内部结构（design/test 组织）
    "bash -lc 'find /home/songwenlong/work/SM4_GCM/sim/vcs_work.vdb -maxdepth 3 | head -30'",
    # 包装脚本真正的 exec 语句
    "bash -lc 'grep -nE \"exec|urg1|ALT_ARCH\" /opt/synopsys2023/vcs/vcs/V-2023.12-SP1/bin/urg | head -10'",
    # urg1 直调（绕过包装脚本），单 vdb
    "bash -lc 'cd /home/songwenlong/work/SM4_GCM/sim && /opt/synopsys2023/vcs/vcs/V-2023.12-SP1/linux64/bin/urg1 -full64 -dir vcs_work.vdb -reportdir vcs_work/log/urg_tb_unit_gcm_ctr -format both; echo URG1_EXIT=$?'",
]
for c in cmds:
    _, o, e = ssh.exec_command(c, timeout=120)
    print("### CMD:", c[:110])
    print(o.read().decode("utf-8", "replace")[:3000])
    err = e.read().decode("utf-8", "replace")
    if err.strip():
        print("[STDERR]", err[:800])
ssh.close()
