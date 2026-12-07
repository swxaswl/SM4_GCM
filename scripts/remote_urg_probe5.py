# -*- coding: utf-8 -*-
"""urg 修复尝试 2：urg1 + LD_LIBRARY_PATH（定位 libhvpapi.so）"""
import paramiko

ssh = paramiko.SSHClient()
ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
ssh.connect("10.10.30.100", username="songwenlong", password="y", timeout=20)

cmds = [
    "bash -lc 'find /opt/synopsys2023/vcs -name \"libhvpapi.so\" 2>/dev/null | head -5'",
    # vdb 命名语义取证：elab/sim 日志里的 vdb 落点
    "bash -lc 'grep -iE \"vdb|coverage database\" /home/songwenlong/work/SM4_GCM/sim/vcs_work/log/vcs_tb_unit_gcm_ctr.log | head -10; echo ---SIMV---; grep -iE \"vdb|coverage\" /home/songwenlong/work/SM4_GCM/sim/vcs_work/log/simv_tb_unit_gcm_ctr.log | head -10; echo ---CMOPT---; cat /home/songwenlong/work/SM4_GCM/sim/vcs_work.vdb/.cmoptions 2>/dev/null | head -5'",
    "bash -lc 'find /home/songwenlong/work/SM4_GCM/sim/vcs_work.vdb/snps -maxdepth 4 | head -25; echo ---CMOPT---; cat /home/songwenlong/work/SM4_GCM/sim/vcs_work.vdb/.cmoptions 2>/dev/null | head -5'",
    "bash -lc 'cd /home/songwenlong/work/SM4_GCM/sim && export VCS_HOME=/opt/synopsys2023/vcs/vcs/V-2023.12-SP1; "
    "export LD_LIBRARY_PATH=$VCS_HOME/linux64/lib:$LD_LIBRARY_PATH; "
    "$VCS_HOME/linux64/bin/urg1 -full64 -dir vcs_work.vdb -reportdir vcs_work/log/urg_tb_unit_gcm_ctr -format both; echo URG1_EXIT=$?'",
]
for c in cmds:
    _, o, e = ssh.exec_command(c, timeout=180)
    print("### CMD:", c[:110])
    print(o.read().decode("utf-8", "replace")[:4000])
    err = e.read().decode("utf-8", "replace")
    if err.strip():
        print("[STDERR]", err[:800])
ssh.close()
