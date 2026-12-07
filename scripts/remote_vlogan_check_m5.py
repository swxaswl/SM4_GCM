# -*- coding: utf-8 -*-
"""remote_vlogan_check_m5.py — M5 ghash_core vlogan 编译 + verilator lint（10.10.30.100）

判据（验收标准 / lessons_learned 2026-12-07-2）：
  - vlogan error=0（产物 sim/vlogan_m5/vlogan_m5.log）；
  - verilator lint UNDRIVEN=0 且 UNUSED=0（Makefile lint 同款：--lint-only -sv -Wall）；
  - 一并复编 M2（sm4_key_exp.sv R-M2-3 补口后回归）。
用法：python scripts/remote_vlogan_check_m5.py
"""
import paramiko

HOST = "10.10.30.100"
USER = "songwenlong"
PW = "y"
BASE = "/home/songwenlong/work/SM4_GCM"

FILES = [
    ("rtl/sm4_gcm_pkg.sv", "sm4_gcm_pkg.sv"),
    ("rtl/ghash_core/ghash_core.sv", "ghash_core.sv"),
    ("rtl/sm4_key_exp/sm4_key_exp.sv", "sm4_key_exp.sv"),
]
SETUP = ("sim/synopsys_sim.setup", "synopsys_sim.setup")


def run(ssh, cmd, timeout=600):
    _, stdout, stderr = ssh.exec_command(cmd, timeout=timeout)
    out = stdout.read().decode("utf-8", "replace")
    err = stderr.read().decode("utf-8", "replace")
    code = stdout.channel.recv_exit_status()
    print(out)
    if err.strip():
        print("[STDERR]", err)
    return code, out, err


def main():
    ssh = paramiko.SSHClient()
    ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    ssh.connect(HOST, username=USER, password=PW, timeout=20)

    # 1) 上传 RTL（原名落 rtl_m5/，避免 DECLFILENAME 文件名告警）
    sftp = ssh.open_sftp()
    try:
        sftp.mkdir(BASE + "/rtl_m5")
    except IOError:
        pass
    for lf, rf in FILES:
        sftp.put(lf, BASE + "/rtl_m5/" + rf)
    sftp.put(SETUP[0], BASE + "/sim/" + SETUP[1])
    sftp.close()

    cmd_vlogan = (
        "bash -lc '"
        "source /opt/tools/synopsys/env.sh >/dev/null 2>&1; "
        "echo ---UPLOAD---; ls -l {b}/rtl_m5/; "
        "cd {b}/sim && mkdir -p vlogan_m5 vcs_work; "
        "vlogan -full64 -sverilog -timescale=1ns/1ps -work lib_rtl "
        "-l vlogan_m5/vlogan_m5.log ../rtl/sm4_gcm_pkg.sv "
        "{b}/rtl_m5/ghash_core.sv {b}/rtl_m5/sm4_key_exp.sv; "
        "echo ---VLOGAN_EXIT---; echo $?; "
        "echo ---ERRORS---; grep -ci \"error\" vlogan_m5/vlogan_m5.log; "
        "echo ---WARN_CNT---; grep -ci \"warning\" vlogan_m5/vlogan_m5.log; "
        "grep -i \"warning\" vlogan_m5/vlogan_m5.log | head -10'"
    ).format(b=BASE)
    run(ssh, cmd_vlogan)

    cmd_lint = (
        "bash -lc '"
        "cd {b}/sim; "
        "verilator --lint-only -sv -Wall --top-module ghash_core -I../rtl "
        "../rtl/sm4_gcm_pkg.sv {b}/rtl_m5/ghash_core.sv "
        "> vlogan_m5/lint_ghash_core.log 2>&1; "
        "echo ---M5_UNDRIVEN---; grep -c \"Warning-UNDRIVEN\" vlogan_m5/lint_ghash_core.log; "
        "echo ---M5_UNUSED---; grep -c \"Warning-UNUSED\" vlogan_m5/lint_ghash_core.log; "
        "echo ---M5_WARNING---; grep -c \"%Warning\" vlogan_m5/lint_ghash_core.log; "
        "cat vlogan_m5/lint_ghash_core.log; "
        "verilator --lint-only -sv -Wall --top-module sm4_key_exp -I../rtl "
        "../rtl/sm4_gcm_pkg.sv {b}/rtl_m5/sm4_key_exp.sv "
        "> vlogan_m5/lint_sm4_key_exp.log 2>&1; "
        "echo ---M2_UNDRIVEN---; grep -c \"Warning-UNDRIVEN\" vlogan_m5/lint_sm4_key_exp.log; "
        "echo ---M2_UNUSED---; grep -c \"Warning-UNUSED\" vlogan_m5/lint_sm4_key_exp.log; "
        "echo ---M2_WARNING---; grep -c \"%Warning\" vlogan_m5/lint_sm4_key_exp.log; "
        "cat vlogan_m5/lint_sm4_key_exp.log'"
    ).format(b=BASE)
    run(ssh, cmd_lint)

    ssh.close()


if __name__ == "__main__":
    main()
