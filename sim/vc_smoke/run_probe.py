# -*- coding: utf-8 -*-
"""VC Formal smoke Round-1 探测：工具/许可/RTL md5/文档示例/命令语法帮助。"""
import hashlib
import io
import shlex
import sys

import paramiko

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")
HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
VCF = "/opt/synopsys2023/vc/vc_formal/V-2023.12-SP2/bin/vcf"
LIC = "/opt/synopsys2023/scl/scl/2023.09/admin/license/Synopsys.dat"
REMOTE_DIR = "/home/songwenlong/work/SM4_GCM/sim/vc_smoke"
LOCAL_RTL = r"D:\DeepSeekWork\SM4_GCM\rtl\gcm_ctr\gcm_ctr.sv"

with open(LOCAL_RTL, "rb") as f:
    print("[LOCAL RTL md5]", hashlib.md5(f.read()).hexdigest())

ssh = paramiko.SSHClient()
ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
ssh.connect(HOST, username=USER, password=PW, timeout=20)

def run(cmd, timeout=300):
    print(f"\n===== $ {cmd}")
    stdin, stdout, stderr = ssh.exec_command("bash -lc " + shlex.quote(cmd), timeout=timeout)
    out = stdout.read().decode("utf-8", "replace")
    err = stderr.read().decode("utf-8", "replace")
    print(out)
    if err.strip():
        print("[STDERR]", err[:2000])
    print("[RC]", stdout.channel.recv_exit_status())
    return out, err

# 1) 工具与用法
run(f"ls -l {VCF} && export SNPSLMD_LICENSE_FILE={LIC} && {VCF} -help 2>&1 | head -60")
# 2) 服务器侧 RTL md5（与本地对比，确认待测 RTL 一致）
run("md5sum /home/songwenlong/work/SM4_GCM/rtl/gcm_ctr/gcm_ctr.sv")
# 3) 安装目录/示例脚本发现
run("ls /opt/synopsys2023/vc/vc_formal/V-2023.12-SP2/")
run("find /opt/synopsys2023/vc/vc_formal/V-2023.12-SP2 -maxdepth 4 \\( -iname '*.tcl' -o -iname '*.f' \\) 2>/dev/null | head -40")
# 4) 上传 help 脚本并跑语法帮助
run(f"mkdir -p {REMOTE_DIR}")
sftp = ssh.open_sftp()
sftp.put(r"D:\DeepSeekWork\SM4_GCM\sim\vc_smoke\vcf_help.tcl", f"{REMOTE_DIR}/vcf_help.tcl")
sftp.close()
run(f"export SNPSLMD_LICENSE_FILE={LIC} && export LM_LICENSE_FILE={LIC} && cd {REMOTE_DIR} && {VCF} -f vcf_help.tcl 2>&1 | head -120", timeout=600)
ssh.close()
