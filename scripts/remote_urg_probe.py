# -*- coding: utf-8 -*-
"""urg 失败诊断探针：定位 vcsMsgReport 缺失 / urg 包装脚本问题"""
import paramiko

ssh = paramiko.SSHClient()
ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
ssh.connect("10.10.30.100", username="songwenlong", password="y", timeout=20)

cmds = [
    "bash -lc 'export VCS_HOME=/opt/synopsys2023/vcs/vcs/V-2023.12-SP1; sed -n \"85,115p\" $VCS_HOME/bin/urg'",
    "bash -lc 'export VCS_HOME=/opt/synopsys2023/vcs/vcs/V-2023.12-SP1; ls $VCS_HOME/bin | grep -iE \"msg|urg\"; echo ---TOP---; ls $VCS_HOME; echo ---VDB---; ls -d /home/songwenlong/work/SM4_GCM/sim/vcs_work/*.vdb 2>/dev/null'",
    "bash -lc 'head -30 /opt/tools/synopsys/env.sh'",
    "bash -lc 'export VCS_HOME=/opt/synopsys2023/vcs/vcs/V-2023.12-SP1; find $VCS_HOME -name \"vcsMsgReport*\" 2>/dev/null | head'",
]
for c in cmds:
    _, o, e = ssh.exec_command(c, timeout=60)
    print("### CMD:", c[:100])
    print(o.read().decode("utf-8", "replace"))
    err = e.read().decode("utf-8", "replace")
    if err.strip():
        print("[STDERR]", err[:500])
ssh.close()
