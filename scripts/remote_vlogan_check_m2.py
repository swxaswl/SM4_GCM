# -*- coding: utf-8 -*-
"""M2 sm4_key_exp 编译快检 + verilator lint（M2 新增 / M3 补漏 DEF-2026-12-07-1）

用法：python scripts/remote_vlogan_check_m2.py

产物（服务器 sim/ 下，D-2026-12-07-2 + DEF-2026-12-07-1）：
  sim/vlogan_m2/vlogan_m2.log   —— vlogan -sverilog 编译（error=0 判据）
  sim/lint_m2/lint_m2.log       —— verilator --lint-only -sv -Wall（UNDRIVEN=0/UNUSED=0 判据）
  sim/lint_m3/lint_m3.log       —— M3 补漏同款 lint
"""
import os

import paramiko

HOST = "10.10.30.100"
USER = "songwenlong"
PW = "y"
BASE = "/home/songwenlong/work/SM4_GCM"
LOCAL_FILES = [
    r"D:\DeepSeekWork\SM4_GCM\rtl\sm4_gcm_pkg.sv",
    r"D:\DeepSeekWork\SM4_GCM\rtl\sm4_key_exp\sm4_key_exp.sv",
    r"D:\DeepSeekWork\SM4_GCM\rtl\sm4_enc_core\sm4_enc_core.sv",
    r"D:\DeepSeekWork\SM4_GCM\sim\synopsys_sim.setup",
]
REMOTE_FILES = [
    "rtl/sm4_gcm_pkg.sv",
    "rtl/sm4_key_exp/sm4_key_exp.sv",
    "rtl/sm4_enc_core/sm4_enc_core.sv",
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

    # 1) 上传 RTL 与 setup
    sftp = ssh.open_sftp()
    for lf, rf in zip(LOCAL_FILES, REMOTE_FILES):
        rl = BASE + "/" + rf
        run(ssh, "mkdir -p " + os.path.dirname(rl))
        sftp.put(lf, rl)
        print("[UPLOAD]", rf, "ok")
    sftp.close()

    # 2) vlogan 编译 M2（pkg + sm4_key_exp），产物落 sim/vlogan_m2/
    cmd = (
        "bash -lc '"
        "source /opt/tools/synopsys/env.sh >/dev/null 2>&1; "
        "cd {b}/sim && mkdir -p vlogan_m2 vcs_work; "
        "vlogan -full64 -sverilog -timescale=1ns/1ps -work lib_rtl "
        "-l vlogan_m2/vlogan_m2.log ../rtl/sm4_gcm_pkg.sv ../rtl/sm4_key_exp/sm4_key_exp.sv; "
        "echo VLOGAN_EXIT=$?; "
        "echo ---ERRORS---; grep -i \"error\" vlogan_m2/vlogan_m2.log | head -20; "
        "echo ---WARN_CNT---; grep -ci \"warning\" vlogan_m2/vlogan_m2.log'"
    ).format(b=BASE)
    code, out, err = run(ssh, cmd)
    print("[VLOGAN_M2] ssh exit=", code)
    print(out)
    if err.strip():
        print("[VLOGAN_M2][stderr]", err)

    # 3) verilator lint M2（判据 UNDRIVEN=0、UNUSED=0）
    cmd = (
        "bash -lc '"
        "cd {b}/sim && mkdir -p lint_m2; "
        "verilator --lint-only -sv -Wall --top-module sm4_key_exp "
        "../rtl/sm4_key_exp/sm4_key_exp.sv > lint_m2/lint_m2.log 2>&1; "
        "echo LINT_EXIT=$?; "
        "echo ---UNDRIVEN---; grep -c \"UNDRIVEN\" lint_m2/lint_m2.log; "
        "echo ---UNUSED---; grep -c \"UNUSED\" lint_m2/lint_m2.log; "
        "echo ---LOG---; cat lint_m2/lint_m2.log'"
    ).format(b=BASE)
    code, out, err = run(ssh, cmd)
    print("[LINT_M2] ssh exit=", code)
    print(out)
    if err.strip():
        print("[LINT_M2][stderr]", err)

    # 4) verilator lint M3（补漏 DEF-2026-12-07-1，判据同上）
    cmd = (
        "bash -lc '"
        "cd {b}/sim && mkdir -p lint_m3; "
        "verilator --lint-only -sv -Wall --top-module sm4_enc_core "
        "../rtl/sm4_enc_core/sm4_enc_core.sv > lint_m3/lint_m3.log 2>&1; "
        "echo LINT_EXIT=$?; "
        "echo ---UNDRIVEN---; grep -c \"UNDRIVEN\" lint_m3/lint_m3.log; "
        "echo ---UNUSED---; grep -c \"UNUSED\" lint_m3/lint_m3.log; "
        "echo ---LOG_HEAD---; head -60 lint_m3/lint_m3.log'"
    ).format(b=BASE)
    code, out, err = run(ssh, cmd)
    print("[LINT_M3] ssh exit=", code)
    print(out)
    if err.strip():
        print("[LINT_M3][stderr]", err)

    ssh.close()


if __name__ == "__main__":
    main()
