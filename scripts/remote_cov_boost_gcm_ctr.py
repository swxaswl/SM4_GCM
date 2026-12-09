# -*- coding: utf-8 -*-
"""D-2026-12-08-7 覆盖率补强复测：tb_unit_gcm_ctr（补定向用例后 COV=1 重跑）。
上传 tb/unit/tb_unit_gcm_ctr.sv -> make coverage TB=tb_unit_gcm_ctr SEED=1 ->
judge 核对（[TESTCASE] FAIL=0 且 TB_RESULT: PASS）-> 回传 urg dashboard 与日志。
归档：sim/logs/20261208_cov_boost/（D-2 新目录，不覆盖旧归档）。
"""
import io
import os
import re
import shlex
import sys
import tarfile

import paramiko

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")

HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
RROOT = "/home/songwenlong/work/SM4_GCM"
LROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
VCS_HOME = "/opt/synopsys2023/vcs/vcs/V-2023.12-SP1"
URG = f"{VCS_HOME}/linux64/bin/urg1"
TAG = "20261208_cov_boost"
LOGDIR = os.path.join(LROOT, "sim", "logs", TAG)
TB = "tb_unit_gcm_ctr"


def run_cmd(ssh, cmd, timeout=3600):
    script = f"source /opt/tools/synopsys/env.sh 2>/dev/null; {cmd}"
    full = "bash -lc " + shlex.quote(script)
    print(f"[CMD] {cmd}", flush=True)
    stdin, stdout, stderr = ssh.exec_command(full, timeout=timeout)
    out = stdout.read().decode("utf-8", "replace")
    err = stderr.read().decode("utf-8", "replace")
    rc = stdout.channel.recv_exit_status()
    print(out)
    if err.strip():
        print(f"[STDERR]\n{err}")
    print(f"[EXIT] rc={rc}", flush=True)
    return rc, out + "\n" + err


def main():
    os.makedirs(LOGDIR, exist_ok=True)
    ssh = paramiko.SSHClient()
    ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    ssh.connect(HOST, username=USER, password=PW, timeout=20)
    sftp = ssh.open_sftp()
    try:
        # 1) 上传补强后的 TB（只动 TB，不改 RTL/Makefile/判据）
        lp = os.path.join(LROOT, "tb", "unit", f"{TB}.sv")
        sftp.put(lp, f"{RROOT}/tb/unit/{TB}.sv")
        print(f"[UPLOAD] tb/unit/{TB}.sv ok", flush=True)

        # 2) COV=1 重跑（make coverage = run_analysis + elab COV=1 + sim COV=1 + urg）
        cov_env = (f"export VCS_HOME={VCS_HOME}; "
                   f"export LD_LIBRARY_PATH=$VCS_HOME/linux64/lib:$LD_LIBRARY_PATH; ")
        rc, out = run_cmd(ssh, f"cd {RROOT}/sim && {cov_env} make coverage TB={TB} SEED=1 "
                               f"URG={URG} 2>&1", timeout=5400)

        # 3) judge 核对（判据不动：[TESTCASE] FAIL=0 且 TB_RESULT: PASS）
        logtxt = ""
        sftp.get(f"{RROOT}/sim/vcs_work/log/simv_{TB}.log",
                 os.path.join(LOGDIR, f"simv_{TB}_covboost.log"))
        with open(os.path.join(LOGDIR, f"simv_{TB}_covboost.log"), encoding="utf-8",
                  errors="replace") as f:
            logtxt = f.read()
        tcs = re.findall(r"^\[TESTCASE\].*$", logtxt, re.M)
        for t in tcs:
            print("[TC]", t)
        fails = [t for t in tcs if "FAIL" in t]
        passed = "TB_RESULT: PASS" in logtxt
        print(f"[JUDGE] testcase_fail={len(fails)} tb_result_pass={passed}", flush=True)

        # 4) 回传 urg 报告（dashboard/modinfo 文本）+ 归档
        run_cmd(ssh, f"cd {RROOT}/sim && rm -rf /tmp/{TAG}_urg && "
                     f"cp -rf vcs_work/log/urg_{TB} /tmp/{TAG}_urg && "
                     f"cd /tmp && tar czf {TAG}_urg.tgz {TAG}_urg", timeout=300)
        sftp.get(f"/tmp/{TAG}_urg.tgz", os.path.join(LOGDIR, f"{TAG}_urg.tgz"))
        with tarfile.open(os.path.join(LOGDIR, f"{TAG}_urg.tgz")) as t:
            try:
                t.extractall(LOGDIR, filter="data")
            except TypeError:
                t.extractall(LOGDIR)
        db = os.path.join(LOGDIR, f"{TAG}_urg", "dashboard.txt")
        if os.path.exists(db):
            txt = open(db, encoding="utf-8", errors="replace").read()
            m = re.search(r"SCORE\s+LINE\s+COND\s+TOGGLE FSM\s+BRANCH\s*\n([\d.\s]+)", txt)
            if m:
                print("[COV-AFTER]", " ".join(m.group(1).split()))
        print("[ARCHIVE]", LOGDIR, flush=True)
    finally:
        sftp.close()
        ssh.close()
    print("==== DONE ====")


if __name__ == "__main__":
    main()
