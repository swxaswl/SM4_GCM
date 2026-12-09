# -*- coding: utf-8 -*-
"""VC Formal smoke 主驱动：上传产物 -> 跑 vcf_smoke.tcl -> 回取日志。"""
import io
import shlex
import sys

import paramiko

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")
HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
VCF = "/opt/synopsys2023/vc/vc_formal/V-2023.12-SP2/bin/vcf"
LIC = "/opt/synopsys2023/scl/scl/2023.09/admin/license/Synopsys.dat"
REMOTE_ROOT = "/home/songwenlong/work/SM4_GCM"
REMOTE_DIR = f"{REMOTE_ROOT}/sim/vc_smoke"
LOCAL_DIR = r"D:\DeepSeekWork\SM4_GCM\sim\vc_smoke"
VCF_EX = "/opt/synopsys2023/vc/vc_formal/V-2023.12-SP2/doc/vcst/examples/FPV/FPV/solution/run_batch.tcl"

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

# 1) 上传 smoke 产物（3 个文件）
run(f"mkdir -p {REMOTE_DIR}")
sftp = ssh.open_sftp()
for name in ("gcm_ctr_props.sv", "files.f", "vcf_smoke.tcl"):
    sftp.put(f"{LOCAL_DIR}\\{name}", f"{REMOTE_DIR}/{name}")
    print("[UPLOAD]", name)

# 2) 端到端跑 vcf（许可：SNPSLMD_LICENSE_FILE 指向 Synopsys.dat；env.sh 提供 VC_STATIC_HOME）
run(f"source /opt/tools/synopsys/env.sh 2>/dev/null; export SNPSLMD_LICENSE_FILE={LIC}; export LM_LICENSE_FILE={LIC}; "
    f"cd {REMOTE_ROOT} && {VCF} -f sim/vc_smoke/vcf_smoke.tcl 2>&1 | tee sim/vc_smoke/vcf_smoke_run_r2.log", timeout=900)

# 3) 回取日志 + 官方 run_batch.tcl 备查
for remote, local in ((f"{REMOTE_DIR}/vcf_smoke_run_r2.log", f"{LOCAL_DIR}\\vcf_smoke_run_r2.log"),
                      (VCF_EX, f"{LOCAL_DIR}\\official_run_batch.tcl")):
    try:
        sftp.get(remote, local)
        print("[FETCH]", remote, "->", local)
    except Exception as e:
        print("[FETCH-FAIL]", remote, e)
sftp.close()
ssh.close()
