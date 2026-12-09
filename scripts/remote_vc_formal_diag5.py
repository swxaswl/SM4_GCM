# -*- coding: utf-8 -*-
"""remote_vc_formal_diag5.py — 读 GRID_DEBUG/README + Simon 消息 'Unable to add VP' + report_grid_usage。"""
import sys
import paramiko

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
VCFHOME = "/opt/synopsys2023/vc/vc_formal/V-2023.12-SP2"
LIC = "/opt/synopsys2023/scl/scl/2023.09/admin/license/Synopsys.dat"
RSMOKE = "/home/songwenlong/work/SM4_GCM/sim/vc_smoke"

CMDS = [
    # 厂商 GRID_DEBUG README（Unable to add VP 官方排障指引）
    f"cat {VCFHOME}/doc/vcst/examples/GRID_DEBUG/README 2>/dev/null | head -n 100",
    # Simon 消息目录里的 ORCH_FATAL / add VP 说明
    f"grep -rn 'add VP\\|ORCH_FATAL' {VCFHOME}/doc/vcst/VC_Formal_Docs/HTML_GUI/vc_static_command_reference_guide/*imon* "
    f"{VCFHOME}/doc/vcst/VC_Formal_Docs/HTML_GUI/*/*imon* 2>/dev/null | head -n 10; "
    f"find {VCFHOME}/doc -iname '*imon*' | head -n 5",
    # 一个极小 vcf 会话只查 grid 配置（不跑 prove）
    f"cd {RSMOKE} && source /opt/tools/synopsys/env.sh && "
    f"export SNPSLMD_LICENSE_FILE={LIC}; "
    f"echo 'report_grid_usage; get_fml_var *grid*; exit' | "
    f"{VCFHOME}/bin/vcf -f /dev/stdin > grid_probe.log 2>&1; tail -n 30 grid_probe.log",
    # 全局 grid/grs 配置文件排查
    f"ls -la /etc/*cdpl* /etc/*grs* /etc/*snps* 2>/dev/null; "
    f"find {VCFHOME}/admin -maxdepth 2 -type f 2>/dev/null | head -n 10; "
    f"ls -la ~/ | grep -iE 'grs|grid|cdpl|synopsys' ",
]

c = paramiko.SSHClient()
c.set_missing_host_key_policy(paramiko.AutoAddPolicy())
c.connect(HOST, username=USER, password=PW, timeout=15)
for cmd in CMDS:
    print(f"[CMD] {cmd[:130]}...", flush=True)
    _, out, err = c.exec_command(cmd, timeout=180)
    print(out.read().decode("utf-8", "replace"), flush=True)
    e = err.read().decode("utf-8", "replace")
    if e.strip():
        print("[STDERR]", e, flush=True)
c.close()
