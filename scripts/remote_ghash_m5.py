# -*- coding: utf-8 -*-
"""remote_ghash_m5.py — M5 ghash_core TB/数值回归远程执行（paramiko 服务器 10.10.30.100）
用法：python scripts/remote_ghash_m5.py {upload|run|cov|full|archive}
  upload : 上传 TB/RTL/filelist/golden 到服务器工作区
  run    : make run TB=tb_unit_ghash_core + make run TB=tb_unit_ghash_tag
  cov    : make coverage（2 个 TB，COV=1+urg1，LD_LIBRARY_PATH 补 libhvpapi）+ make lint
  full   : make regression（5 TB 回归）+ cov 项
  archive: 服务器归档 sim/logs/20261207_ghash/ 并下载 tgz 到本地同路径（D-2）
凭据：doc/server_access.md（songwenlong / paramiko 免交互）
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
ARCH = "20261207_ghash"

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

GHASH_TBS = ["tb_unit_ghash_core", "tb_unit_ghash_tag"]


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
    phase = sys.argv[1] if len(sys.argv) > 1 else "run"
    ssh = connect()
    sftp = ssh.open_sftp()
    try:
        if phase in ("upload", "run", "full", "dbg"):
            for rel in FILES:
                lp = os.path.join(LROOT, rel.replace("/", os.sep))
                rp = f"{RROOT}/{rel}"
                run_cmd(ssh, f"mkdir -p {os.path.dirname(rp)}")
                sftp.put(lp, rp)
                print(f"[UPLOAD] {rel} ok", flush=True)

        if phase == "run":
            rcs = []
            for tb in GHASH_TBS:
                rcs.append((tb, run_cmd(ssh, f"cd {RROOT}/sim && make run TB={tb} 2>&1",
                                        timeout=3600)))
            print("[SUMMARY] " + "; ".join(f"{tb} rc={rc}" for tb, rc in rcs))

        if phase == "dbg":
            # 调试模式：单向量 + DUT 内部状态打印（不参与判定）
            # (向量, 额外 plusargs)——REV_PACK 反向 lane 用于隔离块通路/成块缺陷
            runs = [("GCM-D01", ""), ("GCM-D01", "+REV_PACK=1"),
                    ("GCM-D07", "+REV_PACK=1")]
            for v, extra in runs:
                run_cmd(
                    ssh,
                    f"cd {RROOT}/sim && make run TB=tb_unit_ghash_core "
                    f'SIMV_OPTS="-ucli -i vcs_work/dump_fsdb_tb_unit_ghash_core.tcl +fsdb+delta '
                    f"+ntb_random_seed=1 +VEC_ONLY={v} +DBG=1 {extra}\" 2>&1",
                    timeout=3600,
                )

        if phase in ("full", "cov"):
            rc_r = -1
            if phase == "full":
                rc_r = run_cmd(ssh, f"cd {RROOT}/sim && make regression 2>&1", timeout=7200)
            vcs_home = "/opt/synopsys2023/vcs/vcs/V-2023.12-SP1"
            cov_env = (
                f"export VCS_HOME={vcs_home}; "
                f"export LD_LIBRARY_PATH=$VCS_HOME/linux64/lib:$LD_LIBRARY_PATH; "
            )
            covs = []
            for tb in GHASH_TBS:
                covs.append((tb, run_cmd(
                    ssh,
                    f"cd {RROOT}/sim && {cov_env} make coverage TB={tb} "
                    f"URG=$VCS_HOME/linux64/bin/urg1 2>&1",
                    timeout=3600,
                )))
            rc_l = run_cmd(
                ssh,
                f"cd {RROOT}/sim && make lint 2>&1 | tee vcs_work/log/lint_m5_ghash.log; "
                f"exit ${{PIPESTATUS[0]}}",
            )
            print(f"[SUMMARY] regression rc={rc_r}; "
                  + "; ".join(f"cov {tb} rc={rc}" for tb, rc in covs)
                  + f"; lint rc={rc_l}")

        if phase in ("archive", "full"):
            rc_a = run_cmd(
                ssh,
                f"cd {RROOT}/sim && rm -rf logs/{ARCH} && mkdir -p logs/{ARCH} && "
                f"cp -f vcs_work/log/vlogan_lib_rtl.log vcs_work/log/vlogan_lib_tb.log "
                f"vcs_work/log/vcs_tb_unit_ghash_core.log vcs_work/log/simv_tb_unit_ghash_core.log "
                f"vcs_work/log/vcs_tb_unit_ghash_tag.log vcs_work/log/simv_tb_unit_ghash_tag.log "
                f"logs/{ARCH}/ 2>/dev/null; "
                f"cp -f vcs_work/log/reg_tb_unit_*.log logs/{ARCH}/ 2>/dev/null; "
                f"cp -f vcs_work/log/lint_*.log logs/{ARCH}/ 2>/dev/null; "
                f"cp -rf vcs_work/log/urg_tb_unit_ghash_core logs/{ARCH}/urg_tb_unit_ghash_core 2>/dev/null; "
                f"cp -rf vcs_work/log/urg_tb_unit_ghash_tag logs/{ARCH}/urg_tb_unit_ghash_tag 2>/dev/null; "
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
