# -*- coding: utf-8 -*-
"""M10 gcm_err_obs 编译/lint 自测：vlogan 编译 + verilator lint（10.10.30.100）

用法：python scripts/remote_vlogan_check_m10.py
判据（lessons_learned 2026-12-07-2）：VLOGAN_EXIT=0 且 Error=0；
verilator lint UNDRIVEN=0 且 UNUSED=0。产物落 sim/vlogan_m10/。
"""
import os

import paramiko

HOST = "10.10.30.100"
USER = "songwenlong"
PW = "y"
BASE = "/home/songwenlong/work/SM4_GCM"
LOCAL_FILES = [
    r"D:\DeepSeekWork\SM4_GCM\rtl\sm4_gcm_pkg.sv",
    r"D:\DeepSeekWork\SM4_GCM\rtl\gcm_err_obs\gcm_err_obs.sv",
    r"D:\DeepSeekWork\SM4_GCM\sim\synopsys_sim.setup",
]
REMOTE_FILES = [
    "rtl/sm4_gcm_pkg.sv",
    "rtl/gcm_err_obs/gcm_err_obs.sv",
    "sim/synopsys_sim.setup",
]


def run(ssh, cmd, timeout=300):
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
    for lf, rf in zip(LOCAL_FILES, REMOTE_FILES):
        rl = BASE + "/" + rf
        run(ssh, "mkdir -p " + os.path.dirname(rl))
        sftp.put(lf, rl)
        print("[UPLOAD]", rf, "ok")
    sftp.close()

    cmd_vlogan = (
        "bash -lc '"
        "source /opt/tools/synopsys/env.sh >/dev/null 2>&1; "
        "cd {b}/sim && mkdir -p vlogan_m10 vcs_work; "
        "vlogan -full64 -sverilog -timescale=1ns/1ps -work lib_rtl "
        "-l vlogan_m10/vlogan_m10.log ../rtl/sm4_gcm_pkg.sv "
        "../rtl/gcm_err_obs/gcm_err_obs.sv; "
        "echo VLOGAN_EXIT=$?; "
        "echo ---ERRORS---; grep -c \"^Error\" vlogan_m10/vlogan_m10.log; "
        "echo ---WARN_CNT---; grep -c \"^Warning-\\[.*\\]\" vlogan_m10/vlogan_m10.log; "
        "grep \"^Error\" vlogan_m10/vlogan_m10.log | head -20; "
        "grep \"^Warning\" vlogan_m10/vlogan_m10.log | grep -v LNX_OS_VERUN | head -20'"
    ).format(b=BASE)
    code, out, err = run(ssh, cmd_vlogan)
    print("[VLOGAN] ssh exit=", code)
    print(out)
    if err.strip():
        print("[VLOGAN-STDERR]", err)

    cmd_lint = (
        "bash -lc '"
        "cd {b}/sim && "
        "verilator --lint-only -sv -Wall --top-module gcm_err_obs -I../rtl "
        "../rtl/sm4_gcm_pkg.sv ../rtl/gcm_err_obs/gcm_err_obs.sv "
        "> vlogan_m10/lint_m10.log 2>&1; "
        "echo VERILATOR_EXIT=$?; "
        "echo ---UNDRIVEN_CNT---; grep -c \"Warning-UNDRIVEN\" vlogan_m10/lint_m10.log; "
        "echo ---UNUSED_CNT---; grep -c \"Warning-UNUSED\" vlogan_m10/lint_m10.log; "
        "echo ---WARNING_CNT---; grep -c \"%Warning\" vlogan_m10/lint_m10.log; "
        "grep \"%Warning\" vlogan_m10/lint_m10.log | head -30'"
    ).format(b=BASE)
    code, out, err = run(ssh, cmd_lint)
    print("[LINT] ssh exit=", code)
    print(out)
    if err.strip():
        print("[LINT-STDERR]", err)

    ssh.close()


if __name__ == "__main__":
    main()
