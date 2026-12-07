# -*- coding: utf-8 -*-
"""remote_m5_regression.py — M5 修复后全量回归（TB-DEC-EXP 修复后，paramiko 服务器 10.10.30.100）

用法：python scripts/remote_m5_regression.py {upload|reg|lint|cov|archive|full}
  upload  : 上传 RTL/TB/filelist/golden/Makefile 到服务器工作区（含 TB-DEC-EXP 修复）
  reg     : make regression（5 TB：gcm_ctr / sm4_key_exp / sm4_enc_core / ghash_core / ghash_tag）
  lint    : make lint（verilator --lint-only -sv -Wall RTL）
  cov     : make coverage（默认 5 TB 全跑，COV=1 + urg1，LD_LIBRARY_PATH 补 libhvpapi）
  archive : 服务器归档 sim/logs/20261207_m5_regression/（D-2 新目录，不覆盖旧归档）并下载 tgz
  full    : upload -> reg -> lint -> cov -> archive
凭据：doc/server_access.md（songwenlong / paramiko 免交互）
红线：不改 RTL；不覆盖旧归档（20261207_ghash / 20261207_m5_fix 等）。
"""
import os
import sys
import time

import paramiko

HOST = "10.10.30.100"
USER = "songwenlong"
PW = "y"
RROOT = "/home/songwenlong/work/SM4_GCM"
LROOT = r"D:\DeepSeekWork\SM4_GCM"
ARCH = "20261207_m5_regression"   # D-2 新目录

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

ALL_TBS = ["tb_unit_gcm_ctr", "tb_unit_sm4_key_exp", "tb_unit_sm4_enc_core",
           "tb_unit_ghash_core", "tb_unit_ghash_tag"]


def connect():
    c = paramiko.SSHClient()
    c.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    c.connect(HOST, username=USER, password=PW, timeout=15)
    return c


def run_cmd(ssh, cmd, timeout=1800):
    full = f"source /opt/tools/synopsys/env.sh >/dev/null 2>&1; {cmd}"
    print(f"[CMD] {cmd}", flush=True)
    t0 = time.time()
    stdin, stdout, stderr = ssh.exec_command(full, timeout=timeout)
    out = stdout.read().decode("utf-8", "replace")
    err = stderr.read().decode("utf-8", "replace")
    rc = stdout.channel.recv_exit_status()
    print(out, end="", flush=True)
    if err.strip():
        print(f"[STDERR]\n{err}", end="", flush=True)
    print(f"[EXIT] rc={rc} elapsed={time.time()-t0:.0f}s", flush=True)
    return rc


def main():
    phases = sys.argv[1:] or ["reg"]
    if "full" in phases:
        phases = ["upload", "reg", "lint", "cov", "archive"]
    ssh = connect()
    sftp = ssh.open_sftp()
    try:
        if "upload" in phases:
            for rel in FILES:
                lp = os.path.join(LROOT, rel.replace("/", os.sep))
                rp = f"{RROOT}/{rel}"
                run_cmd(ssh, f"mkdir -p {os.path.dirname(rp)}")
                sftp.put(lp, rp)
                print(f"[UPLOAD] {rel} ok", flush=True)

        rc_r = -1
        if "reg" in phases:
            rc_r = run_cmd(ssh, f"cd {RROOT}/sim && make regression 2>&1", timeout=7200)
            print(f"[SUMMARY] regression rc={rc_r}", flush=True)

        rc_l = -1
        if "lint" in phases:
            rc_l = run_cmd(
                ssh,
                f"cd {RROOT}/sim && make lint 2>&1 | tee vcs_work/log/lint_m5_regression.log; "
                f"exit ${{PIPESTATUS[0]}}",
            )
            print(f"[SUMMARY] lint rc={rc_l}", flush=True)

        if "cov" in phases:
            vcs_home = "/opt/synopsys2023/vcs/vcs/V-2023.12-SP1"
            cov_env = (
                f"export VCS_HOME={vcs_home}; "
                f"export LD_LIBRARY_PATH=$VCS_HOME/linux64/lib:$LD_LIBRARY_PATH; "
            )
            covs = []
            for tb in ALL_TBS:
                covs.append((tb, run_cmd(
                    ssh,
                    f"cd {RROOT}/sim && {cov_env} make coverage TB={tb} "
                    f"URG=$VCS_HOME/linux64/bin/urg1 2>&1",
                    timeout=3600,
                )))
            print("[SUMMARY] " + "; ".join(f"cov {tb} rc={rc}" for tb, rc in covs), flush=True)

        if "archive" in phases:
            rc_a = run_cmd(
                ssh,
                f"cd {RROOT}/sim && mkdir -p logs/{ARCH} && "
                f"cp -f vcs_work/log/vlogan_*.log vcs_work/log/vcs_*.log "
                f"vcs_work/log/simv_*.log logs/{ARCH}/ 2>/dev/null; "
                f"cp -f vcs_work/log/reg_tb_unit_*.log logs/{ARCH}/ 2>/dev/null; "
                f"cp -f vcs_work/log/lint_*.log logs/{ARCH}/ 2>/dev/null; "
                f"for d in vcs_work/log/urg_tb_unit_*; do "
                f"  [ -d \"$d\" ] && cp -rf \"$d\" logs/{ARCH}/$(basename \"$d\"); done; "
                f"cd logs && tar czf {ARCH}.tgz {ARCH} && ls -la {ARCH}.tgz",
            )
            ldir = os.path.join(LROOT, "sim", "logs", ARCH)
            os.makedirs(ldir, exist_ok=True)
            sftp.get(f"{RROOT}/sim/logs/{ARCH}.tgz", os.path.join(ldir, f"{ARCH}.tgz"))
            print(f"[ARCHIVE] downloaded {ARCH}.tgz -> {ldir} (rc_a={rc_a})", flush=True)
    finally:
        sftp.close()
        ssh.close()


if __name__ == "__main__":
    main()
