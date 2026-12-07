# -*- coding: utf-8 -*-
"""M6 gcm_ctl vlogan 编译检查（paramiko 密码通道，输出日志落盘 sim/vlogan_m6/）"""
import paramiko, os, sys

HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
RHOME = "/home/songwenlong/work/SM4_GCM"
LOC = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

FILES = [
    ("rtl/sm4_gcm_pkg.sv", "rtl"),
    ("rtl/gcm_ctl/gcm_ctl.sv", "rtl/gcm_ctl"),
]

def sh(s, cmd, timeout=300):
    _, so, se = s.exec_command(cmd, timeout=timeout)
    out = so.read().decode("utf-8", "replace")
    err = se.read().decode("utf-8", "replace")
    return out + err

def main():
    c = paramiko.SSHClient()
    c.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    c.connect(HOST, username=USER, password=PW, timeout=30)
    # 上传
    sftp = c.open_sftp()
    for rel, rdir in FILES:
        lp = os.path.join(LOC, rel.replace("/", os.sep))
        rp = f"{RHOME}/{rel}"
        sh(c, f"mkdir -p {RHOME}/{rdir}")
        sftp.put(lp, rp)
        print("uploaded", rel)
    sftp.close()
    # vlogan
    work = f"{RHOME}/sim/vlogan_m6"
    cmd = (
        f"mkdir -p {work} && cd {work} && "
        f"export VCS_HOME=/opt/Synopsys/vcs-mx/O-2018.09-SP2; "
        f"export PATH=$VCS_HOME/bin:$PATH; "
        f"vlogan -sverilog -full64 "
        f"{RHOME}/rtl/sm4_gcm_pkg.sv {RHOME}/rtl/gcm_ctl/gcm_ctl.sv "
        f"> vlogan_m6.log 2>&1; "
        f"echo EXIT=$?; "
        f"grep -cE '^Error|error-' vlogan_m6.log; "
        f"grep -E '^Error|error-|Warning-|Lint' vlogan_m6.log | head -30"
    )
    out = sh(c, cmd, timeout=600)
    print(out)
    # 取日志尾
    tail = sh(c, f"tail -25 {work}/vlogan_m6.log")
    print("--- log tail ---")
    print(tail)
    c.close()

if __name__ == "__main__":
    main()
