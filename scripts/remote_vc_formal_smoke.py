# -*- coding: utf-8 -*-
"""remote_vc_formal_smoke.py — VC Formal FPV 最小 BMC smoke（gcm_ctr M4）端到端。
上传 sim/vc_smoke/{gcm_ctr_smoke_top.sv,run_smoke.tcl} -> 服务器 sim/vc_smoke/ ->
vcf -f run_smoke.tcl（许可 SNPSLMD_LICENSE_FILE=Synopsys.dat）-> 读 smoke_fv_report.txt。
RTL 只读（仅引用 ../../rtl/gcm_ctr/gcm_ctr.sv，不上传/不修改）。"""
import os
import paramiko

HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
RROOT = "/home/songwenlong/work/SM4_GCM"
RSMOKE = f"{RROOT}/sim/vc_smoke"
VCF = "/opt/synopsys2023/vc/vc_formal/V-2023.12-SP2/bin/vcf"
LIC = "/opt/synopsys2023/scl/scl/2023.09/admin/license/Synopsys.dat"

HERE = os.path.dirname(os.path.abspath(__file__))
LSMOKE = os.path.normpath(os.path.join(HERE, "..", "sim", "vc_smoke"))
FILES = ["gcm_ctr_smoke_top.sv", "run_smoke.tcl"]


def run(c, cmd, timeout=600):
    print(f"[CMD] {cmd}", flush=True)
    _, out, err = c.exec_command(cmd, timeout=timeout)
    o = out.read().decode("utf-8", "replace")
    e = err.read().decode("utf-8", "replace")
    print(o, flush=True)
    if e.strip():
        print("[STDERR]", e, flush=True)
    return o, e


c = paramiko.SSHClient()
c.set_missing_host_key_policy(paramiko.AutoAddPolicy())
c.connect(HOST, username=USER, password=PW, timeout=15)

# 0) 前置检查：RTL 在位（只读）、工具在位
run(c, f"[ -f {RROOT}/rtl/gcm_ctr/gcm_ctr.sv ] && echo RTL_OK || echo RTL_MISSING; "
       f"[ -x {VCF} ] && echo VCF_OK || echo VCF_MISSING; "
       f"ls {LIC} >/dev/null 2>&1 && echo LIC_OK || echo LIC_MISSING")

# 1) 建目录 + 上传 smoke 文件（仅 sim/vc_smoke/，可删）
run(c, f"mkdir -p {RSMOKE}")
sftp = c.open_sftp()
for f in FILES:
    sftp.put(os.path.join(LSMOKE, f), f"{RSMOKE}/{f}")
    print(f"[UPLOAD] {f} -> {RSMOKE}/{f}", flush=True)
sftp.close()

# 2) vcf 端到端：analyze→elaborate→prove→report（工作目录=sim/vc_smoke）
#    env.sh 提供 VC_STATIC_HOME/VCS_HOME 等（缺它报 "Error: VC_STATIC_HOME not set"）
run(c, f"pkill -f 'vcf -f run_smoke.tcl' 2>/dev/null; sleep 1; "
       f"cd {RSMOKE} && source /opt/tools/synopsys/env.sh && "
       f"export SNPSLMD_LICENSE_FILE={LIC} LM_LICENSE_FILE={LIC} && "
       f"{VCF} -f run_smoke.tcl > vcf_smoke_run.log 2>&1; echo VCF_EXIT=$?; "
       f"tail -n 40 vcf_smoke_run.log", timeout=600)

# 3) 结果读取
run(c, f"echo '===== smoke_fv_report.txt ====='; cat {RSMOKE}/smoke_fv_report.txt 2>/dev/null; "
       f"echo '===== prove 结果行 ====='; "
       f"grep -Ei 'assert|proven|passed|failed|cex|undetermined|vacuous|bmc|status' "
       f"{RSMOKE}/vcf_smoke_run.log | tail -n 40")

c.close()
