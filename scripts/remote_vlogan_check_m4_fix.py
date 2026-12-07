# -*- coding: utf-8 -*-
"""DEF-2026-12-07-1 修复自测：M4 gcm_ctr vlogan 编译 + verilator lint（10.10.30.100）
用法：python scripts/remote_vlogan_check_m4_fix.py
说明：
  - 自动化走 paramiko 密码通道（doc/server_access.md；lessons_learned #1 禁公钥）；
  - 服务器 VCS 环境须先 source /opt/tools/synopsys/env.sh（非交互 bash 不加载 ~/.bashrc）；
  - 产物统一落 sim/vlogan_m4_fix/（vlogan_m4_fix.log + lint_m4_fix.log）；
  - 判据（lessons_learned 2026-12-07-2）：VLOGAN_EXIT=0 且 error=0；
    verilator lint UNDRIVEN=0 且 UNUSED=0（Makefile lint 同款命令行：--lint-only -sv -Wall）。
"""
import os
import paramiko

HOST = "10.10.30.100"
USER = "songwenlong"
PW = "y"
BASE = "/home/songwenlong/work/SM4_GCM"
LOCAL_FILES = [
    r"D:\DeepSeekWork\SM4_GCM\rtl\sm4_gcm_pkg.sv",
    r"D:\DeepSeekWork\SM4_GCM\rtl\gcm_ctr\gcm_ctr.sv",
    r"D:\DeepSeekWork\SM4_GCM\sim\synopsys_sim.setup",
]
REMOTE_FILES = [
    "rtl/sm4_gcm_pkg.sv",
    "rtl/gcm_ctr/gcm_ctr.sv",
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

    # 2) vlogan 编译（产物 sim/vlogan_m4_fix/）
    cmd_vlogan = (
        "bash -lc '"
        "source /opt/tools/synopsys/env.sh >/dev/null 2>&1; "
        "cd {b}/sim && mkdir -p vlogan_m4_fix vcs_work; "
        "vlogan -full64 -sverilog -timescale=1ns/1ps -work lib_rtl "
        "-l vlogan_m4_fix/vlogan_m4_fix.log ../rtl/sm4_gcm_pkg.sv ../rtl/gcm_ctr/gcm_ctr.sv; "
        "echo VLOGAN_EXIT=$?; "
        "echo ---ERRORS---; grep -ci \"error\" vlogan_m4_fix/vlogan_m4_fix.log; "
        "echo ---WARN_CNT---; grep -ci \"warning\" vlogan_m4_fix/vlogan_m4_fix.log; "
        "grep -i \"warning\" vlogan_m4_fix/vlogan_m4_fix.log | head -10'"
    ).format(b=BASE)
    code, out, err = run(ssh, cmd_vlogan)
    print("[VLOGAN] ssh exit=", code)
    print(out)
    if err.strip():
        print("[VLOGAN-STDERR]", err)

    # 3) verilator lint（Makefile lint 同款命令行；判据 UNDRIVEN=0 / UNUSED=0）
    cmd_lint = (
        "bash -lc '"
        "cd {b}/sim && "
        "verilator --lint-only -sv -Wall --top-module gcm_ctr -I../rtl "
        "../rtl/sm4_gcm_pkg.sv ../rtl/gcm_ctr/gcm_ctr.sv "
        "> vlogan_m4_fix/lint_m4_fix.log 2>&1; "
        "echo VERILATOR_EXIT=$?; "
        "echo ---UNDRIVEN_CNT---; grep -c \"Warning-UNDRIVEN\" vlogan_m4_fix/lint_m4_fix.log; "
        "echo ---UNUSED_CNT---; grep -c \"Warning-UNUSED\" vlogan_m4_fix/lint_m4_fix.log; "
        "echo ---WARNING_CNT---; grep -c \"%Warning\" vlogan_m4_fix/lint_m4_fix.log; "
        "echo ---LINT_LOG---; cat vlogan_m4_fix/lint_m4_fix.log'"
    ).format(b=BASE)
    code, out, err = run(ssh, cmd_lint)
    print("[LINT] ssh exit=", code)
    print(out)
    if err.strip():
        print("[LINT-STDERR]", err)

    ssh.close()


if __name__ == "__main__":
    main()
