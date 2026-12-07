# -*- coding: utf-8 -*-
"""M3 sm4_enc_core / sm4_gcm_pkg 编译快检（10.10.30.100，VCS vlogan -sverilog）

用法：python scripts/remote_vlogan_check_m3.py

说明：
  - 自动化走 paramiko 密码通道（doc/server_access.md；lessons_learned #1 禁公钥）；
  - 服务器 VCS 环境须先 source /opt/tools/synopsys/env.sh（非交互 bash 不加载 ~/.bashrc）；
  - 逻辑库映射见 sim/synopsys_sim.setup（PROJECT_RULES §6：lib_rtl → ./vcs_work/lib_rtl）；
  - 编译在 sim/ 目录执行，源文件按 §6 用 ../ 相对路径，日志落 sim/vlogan_m3/〔D-2026-12-07-2〕。
"""
import os

import paramiko

HOST = "10.10.30.100"
USER = "songwenlong"
PW = "y"
BASE = "/home/songwenlong/work/SM4_GCM"
LOCAL_FILES = [
    r"D:\DeepSeekWork\SM4_GCM\rtl\sm4_gcm_pkg.sv",
    r"D:\DeepSeekWork\SM4_GCM\rtl\sm4_enc_core\sm4_enc_core.sv",
    r"D:\DeepSeekWork\SM4_GCM\sim\synopsys_sim.setup",
]
REMOTE_FILES = [
    "rtl/sm4_gcm_pkg.sv",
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

    # 1) 上传 RTL 与 setup 文件
    sftp = ssh.open_sftp()
    for lf, rf in zip(LOCAL_FILES, REMOTE_FILES):
        rl = BASE + "/" + rf
        run(ssh, "mkdir -p " + os.path.dirname(rl))
        sftp.put(lf, rl)
        print("[UPLOAD]", rf, "ok")
    sftp.close()

    # 2) vlogan 编译 rtl/（-sverilog），产物落 sim/（PROJECT_RULES §6）
    cmd = (
        "bash -lc '"
        "source /opt/tools/synopsys/env.sh >/dev/null 2>&1; "
        "cd {b}/sim && mkdir -p vlogan_m3 vcs_work; "
        "vlogan -full64 -sverilog -timescale=1ns/1ps -work lib_rtl "
        "-l vlogan_m3/vlogan_m3.log ../rtl/sm4_gcm_pkg.sv ../rtl/sm4_enc_core/sm4_enc_core.sv; "
        "echo VLOGAN_EXIT=$?; "
        "echo ---LOG_TAIL---; tail -n 10 vlogan_m3/vlogan_m3.log; "
        "echo ---ERRORS---; grep -i \"error\" vlogan_m3/vlogan_m3.log | head -20; "
        "echo ---WARN_CNT---; grep -ci \"warning\" vlogan_m3/vlogan_m3.log; "
        "grep -i \"warning\" vlogan_m3/vlogan_m3.log | head -10'"
    ).format(b=BASE)
    code, out, err = run(ssh, cmd)
    print("[VLOGAN] ssh exit=", code)
    print(out)
    if err.strip():
        print("[VLOGAN][stderr]", err)

    ssh.close()


if __name__ == "__main__":
    main()
