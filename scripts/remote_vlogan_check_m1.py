# -*- coding: utf-8 -*-
"""M1 sm4_gcm_top 编译/lint 自测：vlogan 编译 + verilator lint（10.10.30.100）

用法：python scripts/remote_vlogan_check_m1.py
判据（lessons_learned 2026-12-07-2）：VLOGAN_EXIT=0 且 Error=0；
verilator lint UNDRIVEN=0 且 UNUSED=0。产物落 sim/vlogan_m1/。
"""
import os

import paramiko

HOST = "10.10.30.100"
USER = "songwenlong"
PW = "y"
BASE = "/home/songwenlong/work/SM4_GCM"
RTL_LOCAL = [
    r"D:\DeepSeekWork\SM4_GCM\rtl\sm4_gcm_pkg.sv",
    r"D:\DeepSeekWork\SM4_GCM\rtl\sm4_key_exp\sm4_key_exp.sv",
    r"D:\DeepSeekWork\SM4_GCM\rtl\sm4_enc_core\sm4_enc_core.sv",
    r"D:\DeepSeekWork\SM4_GCM\rtl\gcm_ctr\gcm_ctr.sv",
    r"D:\DeepSeekWork\SM4_GCM\rtl\ghash_core\ghash_core.sv",
    r"D:\DeepSeekWork\SM4_GCM\rtl\gcm_ctl\gcm_ctl.sv",
    r"D:\DeepSeekWork\SM4_GCM\rtl\gcm_axis_if\gcm_axis_if.sv",
    r"D:\DeepSeekWork\SM4_GCM\rtl\gcm_regs\gcm_regs.sv",
    r"D:\DeepSeekWork\SM4_GCM\rtl\gcm_cfg_cdc\gcm_cfg_cdc.sv",
    r"D:\DeepSeekWork\SM4_GCM\rtl\gcm_err_obs\gcm_err_obs.sv",
    r"D:\DeepSeekWork\SM4_GCM\rtl\sm4_gcm_top\sm4_gcm_top.sv",
]
RTL_REMOTE = [
    "rtl/sm4_gcm_pkg.sv",
    "rtl/sm4_key_exp/sm4_key_exp.sv",
    "rtl/sm4_enc_core/sm4_enc_core.sv",
    "rtl/gcm_ctr/gcm_ctr.sv",
    "rtl/ghash_core/ghash_core.sv",
    "rtl/gcm_ctl/gcm_ctl.sv",
    "rtl/gcm_axis_if/gcm_axis_if.sv",
    "rtl/gcm_regs/gcm_regs.sv",
    "rtl/gcm_cfg_cdc/gcm_cfg_cdc.sv",
    "rtl/gcm_err_obs/gcm_err_obs.sv",
    "rtl/sm4_gcm_top/sm4_gcm_top.sv",
]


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
    for lf, rf in zip(RTL_LOCAL, RTL_REMOTE):
        rl = BASE + "/" + rf
        run(ssh, "mkdir -p " + os.path.dirname(rl))
        sftp.put(lf, rl)
        print("[UPLOAD]", rf, "ok")
    sftp.put(r"D:\DeepSeekWork\SM4_GCM\sim\synopsys_sim.setup", BASE + "/sim/synopsys_sim.setup")
    sftp.close()

    files = " ".join("../" + f for f in RTL_REMOTE)
    cmd_vlogan = (
        "bash -lc '"
        "source /opt/tools/synopsys/env.sh >/dev/null 2>&1; "
        "cd {b}/sim && mkdir -p vlogan_m1 vcs_work; "
        "vlogan -full64 -sverilog -timescale=1ns/1ps -work lib_rtl "
        "-l vlogan_m1/vlogan_m1.log {f}; "
        "echo VLOGAN_EXIT=$?; "
        "echo ---ERRORS---; grep -c \"^Error\" vlogan_m1/vlogan_m1.log; "
        "grep \"^Error\" vlogan_m1/vlogan_m1.log | head -20; "
        "grep \"^Warning\" vlogan_m1/vlogan_m1.log | grep -v LNX_OS_VERUN | head -20'"
    ).format(b=BASE, f=files)
    code, out, err = run(ssh, cmd_vlogan)
    print("[VLOGAN] ssh exit=", code)
    print(out)
    if err.strip():
        print("[VLOGAN-STDERR]", err)

    cmd_lint = (
        "bash -lc '"
        "cd {b}/sim && "
        "verilator --lint-only -sv -Wall --top-module sm4_gcm_top -I../rtl "
        "{f} > vlogan_m1/lint_m1.log 2>&1; "
        "echo VERILATOR_EXIT=$?; "
        "echo ---UNDRIVEN_CNT---; grep -c \"Warning-UNDRIVEN\" vlogan_m1/lint_m1.log; "
        "echo ---UNUSED_CNT---; grep -c \"Warning-UNUSED\" vlogan_m1/lint_m1.log; "
        "echo ---WARNING_CNT---; grep -c \"%Warning\" vlogan_m1/lint_m1.log; "
        "grep \"%Warning\" vlogan_m1/lint_m1.log | head -40'"
    ).format(b=BASE, f=files)
    code, out, err = run(ssh, cmd_lint)
    print("[LINT] ssh exit=", code)
    print(out)
    if err.strip():
        print("[LINT-STDERR]", err)

    ssh.close()


if __name__ == "__main__":
    main()
