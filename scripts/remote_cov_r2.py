# -*- coding: utf-8 -*-
"""D-2026-12-08-9 覆盖率第二轮（B 类大户）复测：
上传 5 个受影响 TB -> 逐个 make coverage TB=... SEED=1（COV=1）-> judge 核对
（[TESTCASE] FAIL=0 且 TB_RESULT: PASS，判据零改动）-> 回传 urg dashboard/modinfo。
归档：sim/logs/20261208_cov_r2/（D-2 新目录）。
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
TAG = "20261208_cov_r2"
LOGDIR = os.path.join(LROOT, "sim", "logs", TAG)
TBS = sys.argv[1:] or [
    "tb_unit_gcm_ctr",
    "tb_unit_ghash_core",
    "tb_unit_ghash_tag",
    "tb_unit_gcm_regs",
    "tb_unit_sm4_key_exp",
]


def run_cmd(ssh, cmd, timeout=5400):
    script = f"source /opt/tools/synopsys/env.sh 2>/dev/null; {cmd}"
    full = "bash -lc " + shlex.quote(script)
    print(f"[CMD] {cmd}", flush=True)
    stdin, stdout, stderr = ssh.exec_command(full, timeout=timeout)
    out = stdout.read().decode("utf-8", "replace")
    err = stderr.read().decode("utf-8", "replace")
    rc = stdout.channel.recv_exit_status()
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
    results = {}
    try:
        # 1) 上传受影响 TB（只动 TB，不改 RTL/Makefile/判据/golden）
        for tb in TBS:
            lp = os.path.join(LROOT, "tb", "unit", f"{tb}.sv")
            sftp.put(lp, f"{RROOT}/tb/unit/{tb}.sv")
            print(f"[UPLOAD] tb/unit/{tb}.sv ok", flush=True)

        cov_env = (f"export VCS_HOME={VCS_HOME}; "
                   f"export LD_LIBRARY_PATH=$VCS_HOME/linux64/lib:$LD_LIBRARY_PATH; ")

        for tb in TBS:
            print(f"\n======== [{tb}] COV=1 复测 ========", flush=True)
            rc, out = run_cmd(ssh, f"cd {RROOT}/sim && {cov_env} make coverage TB={tb} SEED=1 "
                                   f"URG={URG} 2>&1", timeout=5400)

            # judge 核对（判据不动）
            sftp.get(f"{RROOT}/sim/vcs_work/log/simv_{tb}.log",
                     os.path.join(LOGDIR, f"simv_{tb}_r2.log"))
            with open(os.path.join(LOGDIR, f"simv_{tb}_r2.log"), encoding="utf-8",
                      errors="replace") as f:
                logtxt = f.read()
            tcs = re.findall(r"^\[TESTCASE\].*$", logtxt, re.M)
            fails = [t for t in tcs if "FAIL" in t]
            passed = "TB_RESULT: PASS" in logtxt
            print(f"[JUDGE] {tb}: testcase_fail={len(fails)} tb_result_pass={passed}", flush=True)
            for t in fails:
                print("  [FAIL-LINE]", t)
            results[tb] = (len(fails) == 0 and passed)

            # 回传 urg 报告
            run_cmd(ssh, f"cd {RROOT}/sim && rm -rf /tmp/{TAG}_{tb} && "
                         f"cp -rf vcs_work/log/urg_{tb} /tmp/{TAG}_{tb} && "
                         f"cd /tmp && tar czf {TAG}_{tb}.tgz {TAG}_{tb}", timeout=300)
            sftp.get(f"/tmp/{TAG}_{tb}.tgz", os.path.join(LOGDIR, f"{TAG}_{tb}.tgz"))
            with tarfile.open(os.path.join(LOGDIR, f"{TAG}_{tb}.tgz")) as t:
                try:
                    t.extractall(LOGDIR, filter="data")
                except TypeError:
                    t.extractall(LOGDIR)
            db = os.path.join(LOGDIR, f"{TAG}_{tb}", "dashboard.txt")
            if os.path.exists(db):
                txt = open(db, encoding="utf-8", errors="replace").read()
                m = re.search(r"SCORE\s+LINE\s+COND\s+TOGGLE FSM\s+BRANCH\s*\n([\d.\s]+)", txt)
                if m:
                    print(f"[COV-AFTER {tb}]", " ".join(m.group(1).split()))
        print("\n==== SUMMARY ====")
        for tb, ok in results.items():
            print(f"  {tb}: {'PASS' if ok else 'FAIL'}")
        print("[ARCHIVE]", LOGDIR, flush=True)
    finally:
        sftp.close()
        ssh.close()
    print("==== DONE ====")


if __name__ == "__main__":
    main()
