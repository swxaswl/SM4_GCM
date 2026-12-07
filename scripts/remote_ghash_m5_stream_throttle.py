# -*- coding: utf-8 -*-
"""remote_ghash_m5_stream_throttle.py — M5 流级节流改造自证（D-2026-12-07-15，2026-12-07）

用法：python scripts/remote_ghash_m5_stream_throttle.py
  1) upload : 上传流级节流后 RTL + TB/golden（TB 零改动）+ 节流自证工具到 10.10.30.100；
  2) check  : vlogan 编译（sim/vlogan_m5/）+ verilator lint——判据 error=0 / 0 警告；
  3) sim    : 小孙 TB +VEC_ONLY 3 向量 GCM-D01/D04/D07 + 全量 16 向量（功能不回退，
              逐条 [TESTCASE] mismatch 计数）；
  4) thr    : 节流自证（sim/m5_throttle_selfproof/ 独立编译，MODE=1/2/3）：
              3 流 stride-3 每拍 4 块 + 折叠对齐 + 4 流直排反证；
  5) archive: 服务器 sim/logs/20261207_m5_stream_throttle/ 归档并回传本地。
凭据：doc/server_access.md（songwenlong / paramiko 免交互）。
注意：与小孙回归并行（make 流共用 sim/vcs_work）——按派工要求集中在任务后段一次执行。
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
ARCH = "20261207_m5_stream_throttle"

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
    "sim/selfproof/tb_m5_stream_throttle_selfproof.sv",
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
        # ---- 1) 上传（TB/golden 原样，零改动；含节流自证工具）----
        for rel in FILES:
            lp = os.path.join(LROOT, rel.replace("/", os.sep))
            rp = f"{RROOT}/{rel}"
            run_cmd(ssh, f"mkdir -p {os.path.dirname(rp)}")
            sftp.put(lp, rp)
            print(f"[UPLOAD] {rel} ok", flush=True)

        # ---- 2) vlogan 编译 + verilator lint（判据：error=0 / 0 警告）----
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

        # ---- 3) 功能不回归：+VEC_ONLY 3 向量 + 全量 16 向量 ----
        tb = "tb_unit_ghash_core"
        run_cmd(ssh, f"cd {RROOT}/sim && make run_analysis run_elaboration run_simulation "
                     f"TB={tb} SIMV_OPTS=\"{SIMV_OPTS_BASE} +VEC_ONLY={VECS[0]}\" 2>&1",
                timeout=3600)
        run_cmd(ssh, f"cd {RROOT}/sim && cp -f vcs_work/log/simv_{tb}.log "
                     f"vcs_work/log/simv_thr_{VECS[0]}.log")
        for v in VECS[1:]:
            run_cmd(ssh, f"cd {RROOT}/sim && make run_simulation "
                         f"TB={tb} SIMV_OPTS=\"{SIMV_OPTS_BASE} +VEC_ONLY={v}\" 2>&1",
                    timeout=3600)
            run_cmd(ssh, f"cd {RROOT}/sim && cp -f vcs_work/log/simv_{tb}.log "
                         f"vcs_work/log/simv_thr_{v}.log")
        run_cmd(ssh, f"cd {RROOT}/sim && make run_simulation "
                     f"TB={tb} SIMV_OPTS=\"{SIMV_OPTS_BASE}\" 2>&1", timeout=3600)
        run_cmd(ssh, f"cd {RROOT}/sim && cp -f vcs_work/log/simv_{tb}.log "
                     f"vcs_work/log/simv_thr_full.log")

        # ---- 4) 节流自证（独立目录编译，MODE=1/2/3）----
        run_cmd(ssh,
                f"cd {RROOT}/sim && rm -rf m5_throttle_selfproof && mkdir -p m5_throttle_selfproof && "
                f"cd m5_throttle_selfproof && "
                f"vlogan -full64 -sverilog -timescale=1ns/1ps -l vlogan.log "
                f"../../rtl/sm4_gcm_pkg.sv ../../rtl/ghash_core/ghash_core.sv "
                f"../../sim/selfproof/tb_m5_stream_throttle_selfproof.sv; "
                f"echo VLOGAN_EXIT=$?; "
                f"vcs -full64 tb_m5_stream_throttle_selfproof -o simv_thr -l vcs.log; "
                f"echo VCS_EXIT=$?; "
                f"for m in 1 2 3; do ./simv_thr +MODE=$m +CYC=40 -l run_mode$m.log | tail -n 40; done",
                timeout=1800)

        # ---- 汇总解析（[TESTCASE]/[SUMMARY]/[JUDGE]）----
        rc, out = run_cmd(ssh,
                          f"cd {RROOT}/sim && for f in vcs_work/log/simv_thr_*.log; do "
                          f"echo ==== $f ====; grep -E '\\[TESTCASE\\]|\\[SUMMARY\\]|FIRST_MISMATCH' $f; done; "
                          f"for m in 1 2 3; do echo ==== mode$m ====; "
                          f"grep -E '\\[SUMMARY\\]|\\[JUDGE\\]' m5_throttle_selfproof/run_mode$m.log; done")
        for line in out.splitlines():
            if any(k in line for k in ("[TESTCASE]", "[SUMMARY]", "[JUDGE]")):
                print("[JUDGE]", line, flush=True)

        # ---- 5) 归档 + 回传 ----
        run_cmd(ssh,
                f"cd {RROOT}/sim && rm -rf logs/{ARCH} && mkdir -p logs/{ARCH} && "
                f"cp -f vlogan_m5/vlogan_m5.log vlogan_m5/lint_ghash_core.log logs/{ARCH}/ && "
                f"cp -f vcs_work/log/simv_thr_*.log vcs_work/log/vcs_{tb}.log "
                f"vcs_work/log/vlogan_lib_rtl.log vcs_work/log/vlogan_lib_tb.log logs/{ARCH}/ 2>/dev/null; "
                f"cp -f m5_throttle_selfproof/vlogan.log m5_throttle_selfproof/vcs.log "
                f"m5_throttle_selfproof/run_mode*.log logs/{ARCH}/; "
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
