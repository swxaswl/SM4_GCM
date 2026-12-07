# -*- coding: utf-8 -*-
"""remote_ghash_m5_fix_selfproof.py — M5 ghash_core 缺陷修复自证（BUG-M5-A/B/C/D，2026-12-07）

用法：python scripts/remote_ghash_m5_fix_selfproof.py
  1) upload : 上传修复后 RTL + TB/golden（TB 零改动）到 10.10.30.100 工作区；
  2) check  : vlogan 编译（sim/vlogan_m5/vlogan_m5.log）+ verilator lint
              （sim/vlogan_m5/lint_ghash_core.log）——判据 error=0 / UNDRIVEN=0 / UNUSED=0；
  3) sim    : 小孙 TB 调试口自证（+VEC_ONLY 单向量 GCM-D01/D04/D07，不改 TB）+
              全量 16 向量复跑；逐条记录 [TESTCASE] mismatch 计数；
  4) archive: 服务器 sim/logs/20261207_m5_fix/ 归档并回传本地同路径。
凭据：doc/server_access.md（songwenlong / paramiko 免交互）。
"""
import os
import re
import sys

import paramiko

HOST = "10.10.30.100"
USER = "songwenlong"
PW = "y"
RROOT = "/home/songwenlong/work/SM4_GCM"
LROOT = r"D:\DeepSeekWork\SM4_GCM"
ARCH = "20261207_m5_fix"

FILES = [
    "rtl/sm4_gcm_pkg.sv",
    "rtl/gcm_ctr/gcm_ctr.sv",
    "rtl/sm4_key_exp/sm4_key_exp.sv",
    "rtl/sm4_enc_core/sm4_enc_core.sv",
    "rtl/ghash_core/ghash_core.sv",
    "tb/common/tb_utils_pkg.sv",
    "tb/common/golden_file_pkg.sv",
    "tb/common/ghash_stream_pkg.sv",
    "tb/unit/tb_unit_gcm_ctr.sv",
    "tb/unit/tb_unit_sm4_key_exp.sv",
    "tb/unit/tb_unit_sm4_enc_core.sv",
    "tb/unit/tb_unit_ghash_core.sv",
    "tb/unit/tb_unit_ghash_tag.sv",
    "sim/Makefile",
    "sim/filelist",
    "sim/regression.list",
    "sim/synopsys_sim.setup",
    "sim/dump_fsdb_vcs.tcl",
    "tools/golden/vectors/sm4_block_kat_v0.txt",
    "tools/golden/vectors/gcm_vectors_v0.txt",
    "tools/golden/gmssl.version.lock",
]

VECS = ["GCM-D01", "GCM-D04", "GCM-D07"]
SIMV_OPTS_BASE = ("-ucli -i vcs_work/dump_fsdb_tb_unit_ghash_core.tcl +fsdb+delta "
                  "+ntb_random_seed=1")


def connect():
    c = paramiko.SSHClient()
    c.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    c.connect(HOST, username=USER, password=PW, timeout=15)
    return c


def run_cmd(ssh, cmd, timeout=3600):
    full = f"source /opt/tools/synopsys/env.sh >/dev/null 2>&1; {cmd}"
    print(f"[CMD] {cmd}", flush=True)
    stdin, stdout, stderr = ssh.exec_command(full, timeout=timeout)
    out = stdout.read().decode("utf-8", "replace")
    err = stderr.read().decode("utf-8", "replace")
    rc = stdout.channel.recv_exit_status()
    print(out, end="", flush=True)
    if err.strip():
        print(f"[STDERR]\n{err}", end="", flush=True)
    print(f"[EXIT] rc={rc}", flush=True)
    return rc, out


def main():
    ssh = connect()
    sftp = ssh.open_sftp()
    try:
        # ---- 1) 上传（TB/golden 原样，零改动）----
        for rel in FILES:
            lp = os.path.join(LROOT, rel.replace("/", os.sep))
            rp = f"{RROOT}/{rel}"
            run_cmd(ssh, f"mkdir -p {os.path.dirname(rp)}")
            sftp.put(lp, rp)
            print(f"[UPLOAD] {rel} ok", flush=True)

        # ---- 2) vlogan 编译 + verilator lint（sim/vlogan_m5/ 更新）----
        run_cmd(ssh,
                f"cd {RROOT}/sim && mkdir -p vlogan_m5 vcs_work; "
                f"vlogan -full64 -sverilog -timescale=1ns/1ps -work lib_rtl "
                f"-l vlogan_m5/vlogan_m5.log "
                f"../rtl/sm4_gcm_pkg.sv ../rtl/ghash_core/ghash_core.sv; "
                f"echo VLOGAN_EXIT=$?; "
                f"echo ---ERR_CNT---; grep -c \"Error-\\[\" vlogan_m5/vlogan_m5.log; "
                f"echo ---WARN_CNT---; grep -c \"Warning-\\[\" vlogan_m5/vlogan_m5.log; "
                f"verilator --lint-only -sv -Wall --top-module ghash_core -I../rtl "
                f"../rtl/sm4_gcm_pkg.sv ../rtl/ghash_core/ghash_core.sv "
                f"> vlogan_m5/lint_ghash_core.log 2>&1; "
                f"echo VERILATOR_EXIT=$?; "
                f"echo ---UNDRIVEN---; grep -c \"Warning-UNDRIVEN\" vlogan_m5/lint_ghash_core.log; "
                f"echo ---UNUSED---; grep -c \"Warning-UNUSED\" vlogan_m5/lint_ghash_core.log; "
                f"echo ---WARN_ALL---; grep -c \"%Warning\" vlogan_m5/lint_ghash_core.log; "
                f"cat vlogan_m5/lint_ghash_core.log")

        # ---- 3) TB 调试口自证：+VEC_ONLY 单向量 ×3 + 全量 ----
        tb = "tb_unit_ghash_core"
        run_cmd(ssh, f"cd {RROOT}/sim && make run_analysis run_elaboration run_simulation "
                     f"TB={tb} SIMV_OPTS=\"{SIMV_OPTS_BASE} +VEC_ONLY={VECS[0]}\" 2>&1",
                timeout=3600)
        run_cmd(ssh, f"cd {RROOT}/sim && cp -f vcs_work/log/simv_{tb}.log "
                     f"vcs_work/log/simv_fix_{VECS[0]}.log")
        for v in VECS[1:]:
            run_cmd(ssh, f"cd {RROOT}/sim && make run_simulation "
                         f"TB={tb} SIMV_OPTS=\"{SIMV_OPTS_BASE} +VEC_ONLY={v}\" 2>&1",
                    timeout=3600)
            run_cmd(ssh, f"cd {RROOT}/sim && cp -f vcs_work/log/simv_{tb}.log "
                         f"vcs_work/log/simv_fix_{v}.log")
        # 全量 16 向量 + DEC/REJ（回归预检；正式回归由小孙复跑）
        run_cmd(ssh, f"cd {RROOT}/sim && make run_simulation "
                     f"TB={tb} SIMV_OPTS=\"{SIMV_OPTS_BASE}\" 2>&1", timeout=3600)
        run_cmd(ssh, f"cd {RROOT}/sim && cp -f vcs_work/log/simv_{tb}.log "
                     f"vcs_work/log/simv_fix_full.log")

        # ---- 汇总解析（[TESTCASE] 行 + mismatch 计数）----
        rc, out = run_cmd(ssh,
                          f"cd {RROOT}/sim && for f in vcs_work/log/simv_fix_*.log; do "
                          f"echo ==== $f ====; grep -E '\\[TESTCASE\\]|\\[SUMMARY\\]|FIRST_MISMATCH' $f; done")
        for line in out.splitlines():
            if "[TESTCASE]" in line or "[SUMMARY]" in line:
                print("[JUDGE]", line, flush=True)

        # ---- 4) 归档 + 回传 ----
        run_cmd(ssh,
                f"cd {RROOT}/sim && rm -rf logs/{ARCH} && mkdir -p logs/{ARCH} && "
                f"cp -f vlogan_m5/vlogan_m5.log vlogan_m5/lint_ghash_core.log logs/{ARCH}/ && "
                f"cp -f vcs_work/log/simv_fix_*.log vcs_work/log/vcs_{tb}.log "
                f"vcs_work/log/vlogan_lib_rtl.log vcs_work/log/vlogan_lib_tb.log logs/{ARCH}/ 2>/dev/null; "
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
