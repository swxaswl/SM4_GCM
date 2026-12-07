# -*- coding: utf-8 -*-
"""remote_tb_fix_round2.py — TB 两缺陷修复后定向复跑（paramiko 服务器 10.10.30.100）

用法：python scripts/remote_tb_fix_round2.py {upload|run|archive|full}
  upload  : 仅上传 2 个改动 TB（tb_unit_ghash_tag / tb_unit_sm4_key_exp）——
            不上传 RTL（小豪 M5 流级节流 D-15 在途，避免混版覆盖）
  run     : make run TB=tb_unit_sm4_key_exp + make run TB=tb_unit_ghash_tag
  archive : 服务器归档 sim/logs/20261207_tb_fix_round2/（D-2 新目录，不覆盖旧归档）并下载 tgz
  full    : upload -> run -> archive
依据：TB-DEC-PAIR 修复（DEC± 双就绪一次性配对）+ DEF-2026-12-07-3=A 时延语义
      重锚定（D-2026-12-07-14）。
红线：不改 RTL；不覆盖旧归档；本脚本只上传 TB 文件。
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
ARCH = "20261207_tb_fix_round2"   # D-2 归档：新目录，不覆盖 20261207_* 旧归档

# 只上传本轮改动的 TB（红线：RTL 零改动、零上传，避开小豪 M5 在途修改）
FILES = [
    "tb/unit/tb_unit_ghash_tag.sv",
    "tb/unit/tb_unit_sm4_key_exp.sv",
]

TBS = ["tb_unit_sm4_key_exp", "tb_unit_ghash_tag"]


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
    phases = sys.argv[1:] or ["run"]
    if "full" in phases:
        phases = ["upload", "run", "archive"]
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

        rcs = {}
        if "run" in phases:
            for tb in TBS:
                rcs[tb] = run_cmd(ssh, f"cd {RROOT}/sim && make run TB={tb} 2>&1", timeout=3600)
            print("[SUMMARY] " + "; ".join(f"{tb} rc={rc}" for tb, rc in rcs.items()), flush=True)

        if "archive" in phases:
            srcs = " ".join(f"vcs_work/log/vcs_{tb}.log vcs_work/log/simv_{tb}.log" for tb in TBS)
            rc_a = run_cmd(
                ssh,
                f"cd {RROOT}/sim && mkdir -p logs/{ARCH} && "
                f"cp -f vcs_work/log/vlogan_lib_rtl.log vcs_work/log/vlogan_lib_tb.log {srcs} "
                f"logs/{ARCH}/ 2>/dev/null; "
                f"grep -H 'TB_RESULT\\|TESTCASE\\|\\[KEY1\\]\\|\\[REKEY\\]\\|\\[KAT\\]\\|\\[CHAIN\\]\\|\\[TAG\\]\\|\\[H-SUP\\]\\|\\[DEC'"
                f" logs/{ARCH}/simv_*.log > logs/{ARCH}/pass_fail_extract.log 2>/dev/null; "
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
