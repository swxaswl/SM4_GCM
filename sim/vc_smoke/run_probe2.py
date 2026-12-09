# -*- coding: utf-8 -*-
"""VC Formal smoke Round-1.5：补环境（source env.sh / VC_STATIC_HOME）后重跑语法帮助。"""
import io
import shlex
import sys

import paramiko

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")
HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
VCF = "/opt/synopsys2023/vc/vc_formal/V-2023.12-SP2/bin/vcf"
LIC = "/opt/synopsys2023/scl/scl/2023.09/admin/license/Synopsys.dat"
REMOTE_DIR = "/home/songwenlong/work/SM4_GCM/sim/vc_smoke"

ssh = paramiko.SSHClient()
ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
ssh.connect(HOST, username=USER, password=PW, timeout=20)

def run(cmd, timeout=600):
    print(f"\n===== $ {cmd}")
    stdin, stdout, stderr = ssh.exec_command("bash -lc " + shlex.quote(cmd), timeout=timeout)
    out = stdout.read().decode("utf-8", "replace")
    err = stderr.read().decode("utf-8", "replace")
    print(out)
    if err.strip():
        print("[STDERR]", err[:2000])
    print("[RC]", stdout.channel.recv_exit_status())
    return out, err

# 1) 环境脚本内容与关键变量
run("cat /opt/tools/synopsys/env.sh")
run("source /opt/tools/synopsys/env.sh 2>/dev/null; env | grep -iE 'VC_|SNPS|LM_LIC' | sort")
# 2) 带环境重跑 vcf 语法帮助（source env.sh；若 VC_STATIC_HOME 仍缺则显式导出兜底）
run(f"source /opt/tools/synopsys/env.sh 2>/dev/null; export VC_STATIC_HOME=${{VC_STATIC_HOME:-/opt/synopsys2023/vc/vc_formal/V-2023.12-SP2}}; "
    f"export SNPSLMD_LICENSE_FILE={LIC}; export LM_LICENSE_FILE={LIC}; cd {REMOTE_DIR} && {VCF} -f vcf_help.tcl 2>&1 | head -150")
# 3) FPV 示例/文档线索
run("find /opt/synopsys2023/vc/vc_formal/V-2023.12-SP2/doc /opt/synopsys2023/vc/vc_formal/V-2023.12-SP2/packages -maxdepth 4 \\( -iname '*fpv*' -o -iname '*tutorial*' -o -iname '*example*' \\) 2>/dev/null | head -30")
ssh.close()
