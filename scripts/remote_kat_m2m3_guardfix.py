# -*- coding: utf-8 -*-
"""remote_kat_m2m3_guardfix.py — DEF-TB 换钥守卫放宽后 M2/M3 KAT 复跑（定性二选一）

背景：R-M2-3 H 补口后 M2/M3 KAT 首次复跑挂（RK=X、t_wait_rk_valid/t_key_load 守卫
200 拍 vs 实测换钥全程 579 拍=T-L7 口径）。经理裁定先按 TB 守卫疑点复跑定性。
TB 改动：tb_unit_sm4_key_exp/tb_unit_sm4_enc_core 换钥守卫 200→1024（≥579+裕量，
判据语义不变），本脚本复跑定性。

用法：python scripts/remote_kat_m2m3_guardfix.py {upload|run|archive|full}
  upload : 上传 TB/RTL/filelist/golden 到服务器工程
  run    : make run TB=tb_unit_gcm_ctr（基线）+ tb_unit_sm4_key_exp + tb_unit_sm4_enc_core
           （只跑 M2/M3 三 TB；tb_unit_ghash_* 不跑，避免与小豪 M5 修复态冲突）
  archive: 服务器归档 sim/logs/20261207_kat_m2m3_guardfix/（D-2 新目录，不覆盖旧档）并回传
  full   : upload + run + archive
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
ARCH = "20261207_kat_m2m3_guardfix"   # D-2 归档：新目录，不覆盖 20261207_kat_m2m3(_br_am)

TBS = ["tb_unit_gcm_ctr", "tb_unit_sm4_key_exp", "tb_unit_sm4_enc_core"]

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

        if phase in ("run", "full"):
            rcs = {}
            for tb in TBS:
                rcs[tb] = run_cmd(ssh, f"cd {RROOT}/sim && make run TB={tb} 2>&1", timeout=3600)
            # 判据：simv_<TB>.log 含 'TB_RESULT: PASS'
            for tb in TBS:
                run_cmd(ssh, f"grep -H 'TB_RESULT' {RROOT}/sim/vcs_work/log/simv_{tb}.log 2>/dev/null "
                             f"|| echo 'TB_RESULT marker missing in simv_{tb}.log'")
            print(f"[SUMMARY] {rcs}", flush=True)

        if phase in ("archive", "full"):
            srcs = " ".join(f"vcs_work/log/vcs_{tb}.log vcs_work/log/simv_{tb}.log" for tb in TBS)
            rc_a = run_cmd(
                ssh,
                f"cd {RROOT}/sim && rm -rf logs/{ARCH} && mkdir -p logs/{ARCH} && "
                f"cp -f vcs_work/log/vlogan_lib_rtl.log vcs_work/log/vlogan_lib_tb.log {srcs} "
                f"logs/{ARCH}/ 2>/dev/null; "
                f"grep -H 'TB_RESULT\\|TESTCASE\\|\\[REKEY\\]' logs/{ARCH}/simv_*.log > logs/{ARCH}/pass_fail_extract.log 2>/dev/null; "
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
