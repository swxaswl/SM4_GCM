# -*- coding: utf-8 -*-
"""remote_ghash_m5_stream_throttle_fix.py — 节流自证工具 VCS ICPD 修复后复跑（仅步骤 4+5）

背景：首跑 harness 以 TB 过程赋值写 always_ff 变量 ⇒ VCS Error-[ICPD]×4（编译失败 1 次）；
      改为 force 覆盖口径（自证工具）后复跑。回归/vlogan/lint 首跑已绿，不重跑。
用法：python scripts/remote_ghash_m5_stream_throttle_fix.py
"""
import os

import paramiko

HOST = "10.10.30.100"
USER = "songwenlong"
PW = "y"
RROOT = "/home/songwenlong/work/SM4_GCM"
LROOT = r"D:\DeepSeekWork\SM4_GCM"
ARCH = "20261207_m5_stream_throttle"

HARNESS = "sim/selfproof/tb_m5_stream_throttle_selfproof.sv"


def main():
    ssh = paramiko.SSHClient()
    ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    ssh.connect(HOST, username=USER, password=PW, timeout=15)
    sftp = ssh.open_sftp()

    def run(cmd, timeout=1800):
        full = f"source /opt/tools/synopsys/env.sh >/dev/null 2>&1; {cmd}"
        print(f"[CMD] {cmd}", flush=True)
        _, out, err = ssh.exec_command(full, timeout=timeout)
        o = out.read().decode("utf-8", "replace")
        e = err.read().decode("utf-8", "replace")
        rc = out.channel.recv_exit_status()
        print(o, end="", flush=True)
        if e.strip():
            print(f"[STDERR]\n{e}", end="", flush=True)
        print(f"[EXIT] rc={rc}", flush=True)
        return rc, o

    try:
        lp = os.path.join(LROOT, HARNESS.replace("/", os.sep))
        sftp.put(lp, f"{RROOT}/{HARNESS}")
        print(f"[UPLOAD] {HARNESS} ok", flush=True)

        # 仅节流自证：独立目录 vlogan+vcs+MODE 1/2/3
        run(f"cd {RROOT}/sim && rm -rf m5_throttle_selfproof && mkdir -p m5_throttle_selfproof && "
            f"cd m5_throttle_selfproof && "
            f"vlogan -full64 -sverilog -timescale=1ns/1ps -l vlogan.log "
            f"../../rtl/sm4_gcm_pkg.sv ../../rtl/ghash_core/ghash_core.sv "
            f"../../sim/selfproof/tb_m5_stream_throttle_selfproof.sv; "
            f"echo VLOGAN_EXIT=$?; "
            f"vcs -full64 tb_m5_stream_throttle_selfproof -o simv_thr -l vcs.log; "
            f"echo VCS_EXIT=$?; "
            f"for m in 1 2 3; do ./simv_thr +MODE=$m +CYC=40 -l run_mode$m.log > run_mode$m.stdout; "
            f"echo ==== MODE=$m ====; grep -E '\\[SUMMARY\\]|\\[JUDGE\\]' run_mode$m.stdout; done")

        # 归档 + 回传（含模式明细/对齐行）
        run(f"cd {RROOT}/sim && "
            f"cp -f m5_throttle_selfproof/vlogan.log m5_throttle_selfproof/vcs.log "
            f"m5_throttle_selfproof/run_mode*.log m5_throttle_selfproof/run_mode*.stdout "
            f"logs/{ARCH}/ && "
            f"cd logs && tar czf {ARCH}.tgz {ARCH} && ls -la {ARCH}.tgz")
        ldir = os.path.join(LROOT, "sim", "logs", ARCH)
        os.makedirs(ldir, exist_ok=True)
        sftp.get(f"{RROOT}/sim/logs/{ARCH}.tgz", os.path.join(ldir, f"{ARCH}.tgz"))
        print(f"[ARCHIVE] downloaded {ARCH}.tgz -> {ldir}", flush=True)
    finally:
        sftp.close()
        ssh.close()


if __name__ == "__main__":
    main()
