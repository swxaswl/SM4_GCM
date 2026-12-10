# -*- coding: utf-8 -*-
"""DEF-2026-12-09-3 修复双门：vlogan M7 + verilator lint（10.10.30.100）。
用法：python scripts/remote_def3_fix_gate.py
判据（lessons_learned 2026-12-07-2）：VLOGAN_EXIT=0 且 error=0；
verilator lint UNDRIVEN=0 且 UNUSED=0。修后不跑仿真（DEF-6 定位完统一复测）。
"""
import os
import paramiko

HOST = "10.10.30.100"
USER = "songwenlong"
PW = "y"
BASE = "/home/songwenlong/work/SM4_GCM"
LOCAL_FILES = [
    r"D:\DeepSeekWork\SM4_GCM\rtl\sm4_gcm_pkg.sv",
    r"D:\DeepSeekWork\SM4_GCM\rtl\gcm_axis_if\gcm_axis_if.sv",
    r"D:\DeepSeekWork\SM4_GCM\sim\synopsys_sim.setup",
]
REMOTE_FILES = [
    "rtl/sm4_gcm_pkg.sv",
    "rtl/gcm_axis_if/gcm_axis_if.sv",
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
        "cd {b}/sim && mkdir -p vlogan_m7_def3 vcs_work; "
        "vlogan -full64 -sverilog -timescale=1ns/1ps -work lib_rtl "
        "-l vlogan_m7_def3/vlogan_m7.log ../rtl/sm4_gcm_pkg.sv "
        "../rtl/gcm_axis_if/gcm_axis_if.sv; "
        "echo VLOGAN_EXIT=$?; "
        "echo ---ERRORS---; grep -c \"^Error\" vlogan_m7_def3/vlogan_m7.log; "
        "echo ---ERR_LINES---; grep -n \"^Error\" vlogan_m7_def3/vlogan_m7.log | head -10; "
        "echo ---WARN_CNT---; grep -c \"^Warning\" vlogan_m7_def3/vlogan_m7.log; "
        "grep \"^Warning\" vlogan_m7_def3/vlogan_m7.log | grep -v LNX_OS_VERUN | head -15'"
    ).format(b=BASE)
    code, out, err = run(ssh, cmd_vlogan)
    print("[VLOGAN] ssh exit=", code)
    print(out)
    if err.strip():
        print("[VLOGAN-STDERR]", err)

    cmd_lint = (
        "bash -lc '"
        "cd {b}/sim && "
        "verilator --lint-only -sv -Wall --top-module gcm_axis_if -I../rtl "
        "../rtl/sm4_gcm_pkg.sv ../rtl/gcm_axis_if/gcm_axis_if.sv "
        "> vlogan_m7_def3/lint_m7.log 2>&1; "
        "echo VERILATOR_EXIT=$?; "
        "echo ---UNDRIVEN_CNT---; grep -c \"Warning-UNDRIVEN\" vlogan_m7_def3/lint_m7.log; "
        "echo ---UNUSED_CNT---; grep -c \"Warning-UNUSED\" vlogan_m7_def3/lint_m7.log; "
        "echo ---OTHER_WARN---; grep \"%Warning\" vlogan_m7_def3/lint_m7.log | grep -v UNDRIVEN | grep -v UNUSED | head -15'"
    ).format(b=BASE)
    code, out, err = run(ssh, cmd_lint)
    print("[LINT] ssh exit=", code)
    print(out)
    if err.strip():
        print("[LINT-STDERR]", err)

    ssh.close()


if __name__ == "__main__":
    main()
