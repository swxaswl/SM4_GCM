# -*- coding: utf-8 -*-
"""remote_vc_formal_diag.py — VC Formal grid/orchestration 诊断（只读）+ 找 GRID README。"""
import paramiko

HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
RSMOKE = "/home/songwenlong/work/SM4_GCM/sim/vc_smoke"
VCFHOME = "/opt/synopsys2023/vc/vc_formal/V-2023.12-SP2"

CMDS = [
    f"source /opt/tools/synopsys/env.sh >/dev/null 2>&1; "
    f"python3 {VCFHOME}/doc/vcst/examples/GRID_DEBUG/diagnose_fv_run.py "
    f"--directory {RSMOKE} 2>&1 | tail -n 60",
    f"find {VCFHOME}/doc -iname '*GRID*' -maxdepth 6 2>/dev/null | head -n 10",
    f"grep -rl 'Unable to add VP' {VCFHOME}/doc 2>/dev/null | head -n 5; "
    f"grep -rn 'fml_grid\\|grid_mode\\|LSF\\|exec_host' {VCFHOME}/doc/vcst/examples/GRID_DEBUG/* 2>/dev/null | head -n 30",
]

c = paramiko.SSHClient()
c.set_missing_host_key_policy(paramiko.AutoAddPolicy())
c.connect(HOST, username=USER, password=PW, timeout=15)
for cmd in CMDS:
    print(f"[CMD] {cmd}", flush=True)
    _, out, err = c.exec_command(cmd, timeout=180)
    print(out.read().decode("utf-8", "replace"), flush=True)
    e = err.read().decode("utf-8", "replace")
    if e.strip():
        print("[STDERR]", e, flush=True)
c.close()
