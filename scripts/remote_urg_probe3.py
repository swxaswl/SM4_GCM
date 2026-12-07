# -*- coding: utf-8 -*-
"""urg 诊断探针 3：验证 VCS_ARCH_OVERRIDE 修复 vcs -location，定位真实 urg"""
import paramiko

ssh = paramiko.SSHClient()
ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
ssh.connect("10.10.30.100", username="songwenlong", password="y", timeout=20)

cmds = [
    "bash -lc 'export VCS_HOME=/opt/synopsys2023/vcs/vcs/V-2023.12-SP1; ls $VCS_HOME/linux64/bin | head -30; echo ---AMD64---; ls $VCS_HOME/amd64/bin 2>/dev/null | grep -i urg'",
    "bash -lc 'export VCS_HOME=/opt/synopsys2023/vcs/vcs/V-2023.12-SP1; echo \"--no-override:\"; $VCS_HOME/bin/vcs -location 2>&1 | tail -2; echo \"--override linux64:\"; VCS_ARCH_OVERRIDE=linux64 $VCS_HOME/bin/vcs -location 2>&1 | tail -2; echo \"--override amd64:\"; VCS_ARCH_OVERRIDE=amd64 $VCS_HOME/bin/vcs -location 2>&1 | tail -2'",
    "bash -lc 'file /opt/synopsys2023/vcs/vcs/V-2023.12-SP1/linux64/bin/urg1; ls -la /opt/synopsys2023/vcs/vcs/V-2023.12-SP1/linux64/bin/urg1'",
    "bash -lc 'find /home/songwenlong/work/SM4_GCM/sim -maxdepth 3 -name \"*.vdb\" -o -maxdepth 3 -name \"*.vdb*\" 2>/dev/null; echo ---; ls /home/songwenlong/work/SM4_GCM/sim/vcs_work/'",
]
for c in cmds:
    _, o, e = ssh.exec_command(c, timeout=60)
    print("### CMD:", c[:100])
    print(o.read().decode("utf-8", "replace"))
    err = e.read().decode("utf-8", "replace")
    if err.strip():
        print("[STDERR]", err[:500])
ssh.close()
