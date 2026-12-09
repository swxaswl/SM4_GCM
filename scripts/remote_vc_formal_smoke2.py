# -*- coding: utf-8 -*-
"""remote_vc_formal_smoke2.py — VC Formal FPV smoke 终跑（隔离目录 xh_run，避免并行会话目录冲突）。
流程：analyze→elaborate→create_clock/reset→sim_save_reset→check_fv -block→report_fv。
RTL 只读。日志/报告：xh_run/{vcf_run.log, smoke_fv_report.txt}。"""
import os
import sys
import paramiko

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
RROOT = "/home/songwenlong/work/SM4_GCM"
RUN = f"{RROOT}/sim/vc_smoke/xh_run"       # 隔离运行目录（并发会话防冲突）
VCF = "/opt/synopsys2023/vc/vc_formal/V-2023.12-SP2/bin/vcf"
LIC = "/opt/synopsys2023/scl/scl/2023.09/admin/license/Synopsys.dat"

HERE = os.path.dirname(os.path.abspath(__file__))
LSMOKE = os.path.normpath(os.path.join(HERE, "..", "sim", "vc_smoke"))


def run(c, cmd, timeout=600):
    print(f"[CMD] {cmd[:150]}", flush=True)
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

run(c, f"mkdir -p {RUN}")
sftp = c.open_sftp()
for f in ["gcm_ctr_smoke_top.sv", "run_smoke.tcl"]:
    sftp.put(os.path.join(LSMOKE, f), f"{RUN}/{f}")
    print(f"[UPLOAD] {f} -> {RUN}/{f}", flush=True)
sftp.close()

# vcf 端到端（-block 已在 tcl 内：check_fv 同步等 prove 完成）
run(c, f"cd {RUN} && source /opt/tools/synopsys/env.sh && "
       f"export SNPSLMD_LICENSE_FILE={LIC} LM_LICENSE_FILE={LIC} && "
       f"{VCF} -f run_smoke.tcl > vcf_run.log 2>&1; echo VCF_EXIT=$?; "
       f"tail -n 25 vcf_run.log", timeout=600)

# 结果读取
run(c, f"echo '===== smoke_fv_report.txt ====='; cat {RUN}/smoke_fv_report.txt 2>/dev/null; "
       f"echo '===== PROP_I_RESULT ====='; "
       f"grep -E 'PROP_I_RESULT|proven|falsified|undetermined|vacuous|Block Mode|FORMAL_I_RUN' "
       f"{RUN}/vcf_run.log | tail -n 25")

c.close()
