# -*- coding: utf-8 -*-
"""M7 gcm_axis_if 段 1 编译自测：vlogan 编译（10.10.30.100）
用法：python scripts/remote_vlogan_check_m7.py
说明：
  - 自动化走 paramiko 密码通道（doc/server_access.md；lessons_learned #1 禁公钥）；
  - 服务器 VCS 环境须先 source /opt/tools/synopsys/env.sh；
  - 产物落 sim/vlogan_m7/（vlogan_m7.log + lint_m7.log）；
  - 判据（lessons_learned 2026-12-07-2）：VLOGAN_EXIT=0 且 error=0；
    verilator lint UNDRIVEN=0 且 UNUSED=0（Makefile lint 同款命令行）。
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

    # 1) 上传 RTL 与 setup 文件
    sftp = ssh.open_sftp()
    for lf, rf in zip(LOCAL_FILES, REMOTE_FILES):
        rl = BASE + "/" + rf
        run(ssh, "mkdir -p " + os.path.dirname(rl))
        sftp.put(lf, rl)
        print("[UPLOAD]", rf, "ok")
    sftp.close()

    # 2) vlogan 编译（产物 sim/vlogan_m7/）
    cmd_vlogan = (
        "bash -lc '"
        "source /opt/tools/synopsys/env.sh >/dev/null 2>&1; "
        "cd {b}/sim && mkdir -p vlogan_m7 vcs_work; "
        "vlogan -full64 -sverilog -timescale=1ns/1ps -work lib_rtl "
        "-l vlogan_m7/vlogan_m7.log ../rtl/sm4_gcm_pkg.sv "
        "../rtl/gcm_axis_if/gcm_axis_if.sv; "
        "echo VLOGAN_EXIT=$?; "
        "echo ---ERRORS---; grep -c \"^Error\" vlogan_m7/vlogan_m7.log; "
        "echo ---WARN_CNT---; grep -c \"^Warning-\\[.*\\]\" vlogan_m7/vlogan_m7.log; "
        "grep \"^Warning\" vlogan_m7/vlogan_m7.log | grep -v LNX_OS_VERUN | head -20'"
    ).format(b=BASE)
    code, out, err = run(ssh, cmd_vlogan)
    print("[VLOGAN] ssh exit=", code)
    print(out)
    if err.strip():
        print("[VLOGAN-STDERR]", err)

    # 3) verilator lint（判据 UNDRIVEN=0 / UNUSED=0；段 1 仅记录，段 2 收口）
    cmd_lint = (
        "bash -lc '"
        "cd {b}/sim && "
        "verilator --lint-only -sv -Wall --top-module gcm_axis_if -I../rtl "
        "../rtl/sm4_gcm_pkg.sv ../rtl/gcm_axis_if/gcm_axis_if.sv "
        "> vlogan_m7/lint_m7.log 2>&1; "
        "echo VERILATOR_EXIT=$?; "
        "echo ---UNDRIVEN_CNT---; grep -c \"Warning-UNDRIVEN\" vlogan_m7/lint_m7.log; "
        "echo ---UNUSED_CNT---; grep -c \"Warning-UNUSED\" vlogan_m7/lint_m7.log; "
        "echo ---WARNING_CNT---; grep -c \"%Warning\" vlogan_m7/lint_m7.log; "
        "grep \"%Warning\" vlogan_m7/lint_m7.log | head -20'"
    ).format(b=BASE)
    code, out, err = run(ssh, cmd_lint)
    print("[LINT] ssh exit=", code)
    print(out)
    if err.strip():
        print("[LINT-STDERR]", err)

    ssh.close()


if __name__ == "__main__":
    main()
