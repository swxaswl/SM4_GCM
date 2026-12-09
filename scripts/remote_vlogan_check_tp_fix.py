# -*- coding: utf-8 -*-
"""tb_tp_measure.sv 编译缺陷修复自证：bypass_mode 声明前移后 vlogan lib_tb PASS。
用法：python scripts/remote_vlogan_check_tp_fix.py
判据：make run_analysis exit=0 且 vcs_work/log/vlogan_lib_tb.log Error-[IND]=0（error=0）。
仅编译自证，不跑四组吞吐复测（等 DEF-5 ③域复核结论）。
"""
import os
import paramiko

HOST = "10.10.30.100"
USER = "songwenlong"
PW = "y"
BASE = "/home/songwenlong/work/SM4_GCM"
LOCAL = r"D:\DeepSeekWork\SM4_GCM\tb\feature\tb_tp_measure.sv"
REMOTE = "tb/feature/tb_tp_measure.sv"


def run(ssh, cmd, timeout=600):
    _, stdout, stderr = ssh.exec_command(cmd, timeout=timeout)
    out = stdout.read().decode("utf-8", "replace")
    err = stderr.read().decode("utf-8", "replace")
    code = stdout.channel.recv_exit_status()
    return code, out, err


def main():
    ssh = paramiko.SSHClient()
    ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    ssh.connect(HOST, username=USER, password=PW, timeout=20)

    sftp = ssh.open_sftp()
    sftp.put(LOCAL, BASE + "/" + REMOTE)
    sftp.close()
    print("[UPLOAD]", REMOTE, "ok")

    cmd = (
        "bash -lc '"
        "source /opt/tools/synopsys/env.sh >/dev/null 2>&1; "
        "cd {b}/sim && make flists run_analysis TB=tb_tp_measure; "
        "echo MAKE_EXIT=$?; "
        "echo ---LIB_TB_ERR_CNT---; "
        "grep -c \"^Error\" vcs_work/log/vlogan_lib_tb.log; "
        "echo ---LIB_RTL_ERR_CNT---; "
        "grep -c \"^Error\" vcs_work/log/vlogan_lib_rtl.log; "
        "echo ---LIB_TB_TAIL---; tail -5 vcs_work/log/vlogan_lib_tb.log; "
        "grep \"^Error\" vcs_work/log/vlogan_lib_tb.log | head -10'"
    ).format(b=BASE)
    code, out, err = run(ssh, cmd)
    print("[MAKE] ssh exit=", code)
    print(out)
    if err.strip():
        print("[STDERR]", err)
    ssh.close()


if __name__ == "__main__":
    main()
