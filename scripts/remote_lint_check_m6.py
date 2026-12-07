# -*- coding: utf-8 -*-
"""M6 gcm_ctl verilator lint（UNDRIVEN/UNUSED=0 口径）"""
import paramiko, os

HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
RHOME = "/home/songwenlong/work/SM4_GCM"

def main():
    c = paramiko.SSHClient()
    c.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    c.connect(HOST, username=USER, password=PW, timeout=30)
    work = f"{RHOME}/sim/vlogan_m6"
    cmd = (
        f"cd {work} && verilator --lint-only -Wall -Wno-DECLFILENAME -Wno-VARHIDDEN "
        f"--top-module gcm_ctl {RHOME}/rtl/sm4_gcm_pkg.sv {RHOME}/rtl/gcm_ctl/gcm_ctl.sv "
        f"> lint_gcm_ctl.log 2>&1; "
        f"echo EXIT=$?; "
        f"echo UNDRIVEN_COUNT=$(grep -c UNDRIVEN lint_gcm_ctl.log); "
        f"echo UNUSED_COUNT=$(grep -c UNUSED lint_gcm_ctl.log); "
        f"echo WARN_COUNT=$(grep -c '%Warning' lint_gcm_ctl.log); "
        f"grep -E 'UNDRIVEN|UNUSED|%Warning' lint_gcm_ctl.log | head -40"
    )
    out = c.exec_command(cmd, timeout=600)[1].read().decode("utf-8", "replace")
    print(out)
    c.close()

if __name__ == "__main__":
    main()
