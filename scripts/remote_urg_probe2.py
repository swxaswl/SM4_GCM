# -*- coding: utf-8 -*-
"""urg 诊断探针 2：定位包装脚本的 VCS_PROCESS/URG_MODE_STR 与真实 urg 可执行体"""
import paramiko

ssh = paramiko.SSHClient()
ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
ssh.connect("10.10.30.100", username="songwenlong", password="y", timeout=20)

cmds = [
    # 包装脚本头部：VCS_PROCESS / URG_MODE_STR 定义
    "bash -lc 'export VCS_HOME=/opt/synopsys2023/vcs/vcs/V-2023.12-SP1; sed -n \"1,84p\" $VCS_HOME/bin/urg | grep -nE \"VCS_PROCESS|URG_MODE_STR|BASE_STRING|arch|ARCH\"'",
    # 手动执行该查询看输出
    "bash -lc 'export VCS_HOME=/opt/synopsys2023/vcs/vcs/V-2023.12-SP1; $VCS_HOME/bin/vcs -platform 2>&1 | tail -3; echo ---; $VCS_HOME/bin/vcs -ID 2>&1 | tail -3'",
    # 真实 urg 二进制位置
    "bash -lc 'ls /opt/synopsys2023/vcs/vcs/V-2023.12-SP1/linux64/bin | grep -i urg; echo ---; file /opt/synopsys2023/vcs/vcs/V-2023.12-SP1/linux64/bin/urg 2>/dev/null'",
]
for c in cmds:
    _, o, e = ssh.exec_command(c, timeout=60)
    print("### CMD:", c[:100])
    print(o.read().decode("utf-8", "replace"))
    err = e.read().decode("utf-8", "replace")
    if err.strip():
        print("[STDERR]", err[:500])
ssh.close()
