# -*- coding: utf-8 -*-
"""remote_kat_m2m3_br_am.py — M2/M3 KAT 仿真远程执行（R-M2-8 移交：装载通道适配回归）
派生自 scripts/remote_kat_m2m3.py，仅改归档目录 ARCH=20261207_kat_m2m3_br_am（新目录，
不覆盖旧归档 20261207_kat_m2m3/）。
用法：python scripts/remote_kat_m2m3_br_am.py {upload|run|cov|full|archive}
  upload : 上传 TB/RTL/filelist/golden 到服务器工程
  run    : make run TB=tb_unit_sm4_key_exp + make run TB=tb_unit_sm4_enc_core
  cov    : make coverage×2（COV=1+urg1，LD_LIBRARY_PATH 修 libhvpapi）+ make lint
  full   : make regression（3 TB PASS 计数）+ cov 部分
  archive: 服务器归档 sim/logs/20261207_kat_m2m3_br_am/ 并回传本地同路径
凭据：doc/server_access.md（songwenlong / paramiko 密码通道）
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
ARCH = "20261207_kat_m2m3_br_am"

FILES = [
    "rtl/sm4_key_exp/sm4_key_exp.sv",
    "rtl/sm4_enc_core/sm4_enc_core.sv",
    "rtl/sm4_gcm_pkg.sv",
    "rtl/gcm_ctr/gcm_ctr.sv",
    "tb/common/tb_utils_pkg.sv",
    "tb/common/golden_file_pkg.sv",
    "tb/unit/tb_unit_gcm_ctr.sv",
    "tb/unit/tb_unit_sm4_key_exp.sv",
    "tb/unit/tb_unit_sm4_enc_core.sv",
    "sim/Makefile",
    "sim/filelist",
    "sim/regression.list",
    "sim/synopsys_sim.setup",
    "sim/dump_fsdb_vcs.tcl",
    "tools/golden/vectors/sm4_block_kat_v0.txt",
    "tools/golden/vectors/gcm_vectors_v0.txt",
    "tools/golden/gmssl.version.lock",
]


def connect():
    c = paramiko.SSHClient()
    c.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    c.connect(HOST, username=USER, password=PW, timeout=15)
    return c


def run_cmd(ssh, cmd, timeout=1800):
    # 非交互 SSH 不加载 ~/.bashrc（内含 source /opt/tools/synopsys/env.sh），显式 source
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
        if phase in ("upload", "run", "full"):
            for rel in FILES:
                lp = os.path.join(LROOT, rel.replace("/", os.sep))
                rp = f"{RROOT}/{rel}"
                rdir = os.path.dirname(rp)
                run_cmd(ssh, f"mkdir -p {rdir}")
                sftp.put(lp, rp)
                print(f"[UPLOAD] {rel} ok", flush=True)

        if phase == "run":
            rc1 = run_cmd(ssh, f"cd {RROOT}/sim && make run TB=tb_unit_sm4_key_exp 2>&1")
            rc2 = run_cmd(ssh, f"cd {RROOT}/sim && make run TB=tb_unit_sm4_enc_core 2>&1")
            print(f"[SUMMARY] run tb_unit_sm4_key_exp rc={rc1}; tb_unit_sm4_enc_core rc={rc2}")

        if phase in ("full", "cov"):
            if phase == "full":
                rc_r = run_cmd(ssh, f"cd {RROOT}/sim && make regression 2>&1", timeout=3600)
            else:
                rc_r = -1
            # urg1 依赖 libhvpapi.so 位于 $VCS_HOME/linux64/lib（remote_urg_probe6.py 已验证口径）
            vcs_home = "/opt/synopsys2023/vcs/vcs/V-2023.12-SP1"
            cov_env = (
                f"export VCS_HOME={vcs_home}; "
                f"export LD_LIBRARY_PATH=$VCS_HOME/linux64/lib:$LD_LIBRARY_PATH; "
            )
            rc_c1 = run_cmd(
                ssh,
                f"cd {RROOT}/sim && {cov_env} make coverage TB=tb_unit_sm4_key_exp "
                f"URG=$VCS_HOME/linux64/bin/urg1 2>&1",
                timeout=3600,
            )
            rc_c2 = run_cmd(
                ssh,
                f"cd {RROOT}/sim && {cov_env} make coverage TB=tb_unit_sm4_enc_core "
                f"URG=$VCS_HOME/linux64/bin/urg1 2>&1",
                timeout=3600,
            )
            rc_l = run_cmd(
                ssh,
                f"cd {RROOT}/sim && make lint 2>&1 | tee vcs_work/log/lint_m2m3.log; "
                f"exit ${{PIPESTATUS[0]}}",
            )
            print(
                f"[SUMMARY] regression rc={rc_r}; cov_key_exp rc={rc_c1}; "
                f"cov_enc_core rc={rc_c2}; lint rc={rc_l}"
            )

        if phase in ("archive", "full"):
            rc_a = run_cmd(
                ssh,
                f"cd {RROOT}/sim && rm -rf logs/{ARCH} && mkdir -p logs/{ARCH} && "
                f"cp -f vcs_work/log/vlogan_lib_rtl.log vcs_work/log/vlogan_lib_tb.log "
                f"vcs_work/log/vcs_tb_unit_sm4_key_exp.log vcs_work/log/simv_tb_unit_sm4_key_exp.log "
                f"vcs_work/log/vcs_tb_unit_sm4_enc_core.log vcs_work/log/simv_tb_unit_sm4_enc_core.log "
                f"vcs_work/log/reg_tb_unit_gcm_ctr.log vcs_work/log/reg_tb_unit_sm4_key_exp.log "
                f"vcs_work/log/reg_tb_unit_sm4_enc_core.log "
                f"vcs_work/log/lint_m2m3.log "
                f"logs/{ARCH}/ 2>/dev/null; "
                f"cp -f vcs_work/log/lint_*.log logs/{ARCH}/ 2>/dev/null; "
                f"cp -rf vcs_work/log/urg_tb_unit_sm4_key_exp logs/{ARCH}/urg_tb_unit_sm4_key_exp 2>/dev/null; "
                f"cp -rf vcs_work/log/urg_tb_unit_sm4_enc_core logs/{ARCH}/urg_tb_unit_sm4_enc_core 2>/dev/null; "
                f"cd logs && tar czf {ARCH}.tgz {ARCH} && ls -la {ARCH}.tgz",
            )
            ldir = os.path.join(LROOT, "sim", "logs", ARCH)
            os.makedirs(ldir, exist_ok=True)
            sftp.get(f"{RROOT}/sim/logs/{ARCH}.tgz", os.path.join(ldir, f"{ARCH}.tgz"))
            print(f"[ARCHIVE] downloaded {ARCH}.tgz -> {ldir}", flush=True)
    finally:
        sftp.close()
        ssh.close()


if __name__ == "__main__":
    main()
