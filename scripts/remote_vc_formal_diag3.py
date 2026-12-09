# -*- coding: utf-8 -*-
"""remote_vc_formal_diag3.py — set_grid_usage 全文 + tw.log（GBK）安全转储 + grid 现状。"""
import sys
import paramiko

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
RSMOKE = "/home/songwenlong/work/SM4_GCM/sim/vc_smoke"
VCFHOME = "/opt/synopsys2023/vc/vc_formal/V-2023.12-SP2"
HTML = VCFHOME + "/doc/vcst/VC_Formal_Docs/HTML_GUI"

CMDS = [
    # set_grid_usage 语义全文（含默认行为与关闭方式）
    f"python3 - <<'EOF'\n"
    f"import re,html\n"
    f"p='{HTML}/vc_static_command_reference_guide/set_grid_usage.html'\n"
    f"t=open(p,encoding='utf-8',errors='replace').read()\n"
    f"t=re.sub(r'<[^>]+>',' ',t); t=html.unescape(t); t=re.sub(r'\\s+',' ',t)\n"
    f"i=t.find('VC Formal can take advantage')\n"
    f"print(t[i:i+4500])\n"
    f"EOF",
    # tw.log（可能是 GBK/二进制混杂）安全转储尾部 + fpId0 目录
    f"for f in {RSMOKE}/vcst_rtdb/.internal/formal/fpId0/tw/tw.log; do echo =====$f; "
    f"tail -c 4000 $f | iconv -f GBK -t UTF-8 -c | tail -n 40; done; "
    f"ls -la {RSMOKE}/vcst_rtdb/.internal/formal/fpId0/ 2>/dev/null; "
    f"ls {RSMOKE}/vcst_rtdb/.internal/formal/fpId0/tw/ 2>/dev/null",
    # grid 现状：有无 LSF/SGE、用户级 grid 配置
    f"which bsub qsub scontrol 2>/dev/null; env | grep -iE 'lsf|sge|grid|nfp|vcf' ; "
    f"ls ~/.synopsys* ~/.vcf* 2>/dev/null; "
    f"grep -rn 'grid' {RSMOKE}/vcf_smoke_run.log | head -n 20",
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
