# -*- coding: utf-8 -*-
"""remote_vc_formal_diag2.py — 查 set_grid_usage 用法 + tw.log/编排日志找 'Unable to add VP' 根因。"""
import paramiko

HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
RSMOKE = "/home/songwenlong/work/SM4_GCM/sim/vc_smoke"
VCFHOME = "/opt/synopsys2023/vc/vc_formal/V-2023.12-SP2"
HTML = VCFHOME + "/doc/vcst/VC_Formal_Docs/HTML_GUI"

CMDS = [
    # set_grid_usage 语义（看有没有 -off / local 模式）
    f"python3 - <<'EOF'\n"
    f"import re,html\n"
    f"for p in ['{HTML}/vc_static_command_reference_guide/set_grid_usage.html',\n"
    f"          '{HTML}/vc_formal_user_guide/performing_configuring_vc_formal_checks/synopsys_grid_reservation_system.html']:\n"
    f"    try:\n"
    f"        t=open(p,encoding='utf-8',errors='replace').read()\n"
    f"        t=re.sub(r'<[^>]+>',' ',t); t=html.unescape(t); t=re.sub(r'\\s+',' ',t)\n"
    f"        print('=====',p); print(t[:3000])\n"
    f"    except Exception as e: print('ERR',p,e)\n"
    f"EOF",
    # tw.log 与内部日志（GBK 可能，转码看）
    f"for f in {RSMOKE}/vcst_rtdb/.internal/formal/fpId0/tw/tw.log "
    f"{RSMOKE}/vcf_smoke_run.log; do echo =====$f; iconv -f GBK -t UTF-8 -c $f 2>/dev/null | tail -n 30; done",
    # grid 环境：是否有 LSF/SGE
    f"which bsub qsub 2>/dev/null; echo LSF_ENV=$LSF_ENVDIR LSF_SERVERDIR=$LSF_SERVERDIR; "
    f"ls {RSMOKE}/vcst_rtdb/.internal/formal/fpId0/ 2>/dev/null",
]

c = paramiko.SSHClient()
c.set_missing_host_key_policy(paramiko.AutoAddPolicy())
c.connect(HOST, username=USER, password=PW, timeout=15)
for cmd in CMDS:
    print(f"[CMD] {cmd[:120]}...", flush=True)
    _, out, err = c.exec_command(cmd, timeout=180)
    print(out.read().decode("utf-8", "replace"), flush=True)
    e = err.read().decode("utf-8", "replace")
    if e.strip():
        print("[STDERR]", e, flush=True)
c.close()
