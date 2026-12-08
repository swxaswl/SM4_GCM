# -*- coding: utf-8 -*-
"""M8 gcm_regs TB 回归归档：make run + lint + coverage + regression（10.10.30.100）
用法：python scripts/remote_m8_gcm_regs_tb.py
产出：sim/logs/20261207_m8/（TB/lint/覆盖率/回归日志 + RUN_SUMMARY.md，不覆盖旧归档）
判据：make run judge=PASS；回归 total=pass 无 FAIL；verilator UNDRIVEN=0/UNUSED=0。
"""
import os
import sys
import paramiko

HOST = "10.10.30.100"
USER = "songwenlong"
PW = "y"
BASE = "/home/songwenlong/work/SM4_GCM"
LOCAL_ROOT = r"D:\DeepSeekWork\SM4_GCM"
ARCHIVE = os.path.join(LOCAL_ROOT, "sim", "logs", "20261207_m8")

UPLOADS = [
    ("rtl/sm4_gcm_pkg.sv", "rtl/sm4_gcm_pkg.sv"),
    ("rtl/gcm_regs/gcm_regs.sv", "rtl/gcm_regs/gcm_regs.sv"),
    ("rtl/gcm_ctr/gcm_ctr.sv", "rtl/gcm_ctr/gcm_ctr.sv"),
    ("rtl/sm4_key_exp/sm4_key_exp.sv", "rtl/sm4_key_exp/sm4_key_exp.sv"),
    ("rtl/sm4_enc_core/sm4_enc_core.sv", "rtl/sm4_enc_core/sm4_enc_core.sv"),
    ("rtl/ghash_core/ghash_core.sv", "rtl/ghash_core/ghash_core.sv"),
    ("tb/common/tb_utils_pkg.sv", "tb/common/tb_utils_pkg.sv"),
    ("tb/common/golden_file_pkg.sv", "tb/common/golden_file_pkg.sv"),
    ("tb/common/ghash_stream_pkg.sv", "tb/common/ghash_stream_pkg.sv"),
    ("tb/unit/tb_unit_gcm_ctr.sv", "tb/unit/tb_unit_gcm_ctr.sv"),
    ("tb/unit/tb_unit_sm4_key_exp.sv", "tb/unit/tb_unit_sm4_key_exp.sv"),
    ("tb/unit/tb_unit_sm4_enc_core.sv", "tb/unit/tb_unit_sm4_enc_core.sv"),
    ("tb/unit/tb_unit_ghash_core.sv", "tb/unit/tb_unit_ghash_core.sv"),
    ("tb/unit/tb_unit_ghash_tag.sv", "tb/unit/tb_unit_ghash_tag.sv"),
    ("tb/unit/tb_unit_gcm_regs.sv", "tb/unit/tb_unit_gcm_regs.sv"),
    ("sim/Makefile", "sim/Makefile"),
    ("sim/filelist", "sim/filelist"),
    ("sim/regression.list", "sim/regression.list"),
    ("sim/dump_fsdb_vcs.tcl", "sim/dump_fsdb_vcs.tcl"),
    ("sim/synopsys_sim.setup", "sim/synopsys_sim.setup"),
]

console_lines = []


def log(msg):
    print(msg)
    console_lines.append(msg)


def run(ssh, cmd, timeout=1200):
    _, stdout, stderr = ssh.exec_command(cmd, timeout=timeout)
    out = stdout.read().decode("utf-8", "replace")
    err = stderr.read().decode("utf-8", "replace")
    code = stdout.channel.recv_exit_status()
    return code, out, err


def step(ssh, name, cmd, timeout=1200):
    log("==== [STEP] %s ====" % name)
    code, out, err = run(ssh, cmd, timeout)
    log("[STEP] %s exit=%d" % (name, code))
    for line in out.splitlines():
        log("  | " + line)
    if err.strip():
        for line in err.splitlines()[:20]:
            log("  ! " + line)
    return code, out


def main():
    if os.path.exists(ARCHIVE):
        print("[ABORT] 归档目录已存在（不覆盖旧归档）: " + ARCHIVE)
        sys.exit(2)
    os.makedirs(ARCHIVE)

    ssh = paramiko.SSHClient()
    ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    ssh.connect(HOST, username=USER, password=PW, timeout=20)
    sftp = ssh.open_sftp()
    for lf, rf in UPLOADS:
        rl = BASE + "/" + rf
        run(ssh, "mkdir -p " + os.path.dirname(rl))
        sftp.put(os.path.join(LOCAL_ROOT, lf.replace("/", os.sep)), rl)
    sftp.close()
    log("[UPLOAD] %d files ok" % len(UPLOADS))

    env = "bash -lc 'source /opt/tools/synopsys/env.sh >/dev/null 2>&1; cd %s/sim && " % BASE

    # 1) make run TB=tb_unit_gcm_regs
    c1, _ = step(ssh, "make run tb_unit_gcm_regs",
                 env + "mkdir -p log_m8; make run TB=tb_unit_gcm_regs > log_m8/make_run.log 2>&1; "
                       "echo MAKE_RUN_EXIT=$?; tail -n 25 log_m8/make_run.log'")

    # 2) lint：make lint + verilator 专项（gcm_regs top）
    c2, _ = step(ssh, "lint",
                 env + "make lint > log_m8/make_lint.log 2>&1; echo MAKE_LINT_EXIT=$?; "
                       "verilator --lint-only -sv -Wall --top-module gcm_regs -I../rtl "
                       "../rtl/sm4_gcm_pkg.sv ../rtl/gcm_regs/gcm_regs.sv > log_m8/lint_m8_regs.log 2>&1; "
                       "echo VERILATOR_EXIT=$?; "
                       "echo UNDRIVEN=$(grep -c 'Warning-UNDRIVEN' log_m8/lint_m8_regs.log); "
                       "echo UNUSED=$(grep -c 'Warning-UNUSED' log_m8/lint_m8_regs.log); "
                       "echo WARNING=$(grep -c '%Warning' log_m8/lint_m8_regs.log); "
                       "grep '%Warning' log_m8/lint_m8_regs.log | head -10'")

    # 3) coverage（COV=1 + urg）
    c3, _ = step(ssh, "coverage",
                 env + "make coverage TB=tb_unit_gcm_regs > log_m8/make_coverage.log 2>&1; "
                       "echo MAKE_COV_EXIT=$?; tail -n 15 log_m8/make_coverage.log; "
                       "if [ -f vcs_work/log/urg_tb_unit_gcm_regs/dashboard.txt ]; then "
                       "echo ---DASHBOARD---; head -40 vcs_work/log/urg_tb_unit_gcm_regs/dashboard.txt; fi'",
                 timeout=1800)

    # 4) regression（基线不回退 + 新 TB）
    c4, _ = step(ssh, "regression",
                 env + "make regression > log_m8/make_regression.log 2>&1; echo REG_EXIT=$?; "
                       "grep -E '\\[REGRESSION\\]' log_m8/make_regression.log'",
                 timeout=3600)

    # ---- 下载归档 ----
    remote_files = [
        ("log_m8/make_run.log", "make_run.log"),
        ("log_m8/make_lint.log", "make_lint.log"),
        ("log_m8/lint_m8_regs.log", "lint_m8_regs.log"),
        ("log_m8/make_coverage.log", "make_coverage.log"),
        ("log_m8/make_regression.log", "make_regression.log"),
        ("vcs_work/log/vlogan_lib_rtl.log", "vlogan_lib_rtl.log"),
        ("vcs_work/log/vlogan_lib_tb.log", "vlogan_lib_tb.log"),
        ("vcs_work/log/vcs_tb_unit_gcm_regs.log", "vcs_tb_unit_gcm_regs.log"),
        ("vcs_work/log/simv_tb_unit_gcm_regs.log", "simv_tb_unit_gcm_regs.log"),
    ]
    sftp = ssh.open_sftp()
    for rf, lf in remote_files:
        try:
            sftp.get(BASE + "/sim/" + rf, os.path.join(ARCHIVE, lf))
            log("[DL] " + lf)
        except IOError:
            log("[DL][MISS] " + rf)
    # 回归逐 TB 日志
    for rf in sftp.listdir(BASE + "/sim/vcs_work/log"):
        if rf.startswith("reg_tb_") and rf.endswith(".log"):
            sftp.get(BASE + "/sim/vcs_work/log/" + rf, os.path.join(ARCHIVE, rf))
            log("[DL] " + rf)
    # urg 覆盖率报告（文本件）
    try:
        for rf in sftp.listdir(BASE + "/sim/vcs_work/log/urg_tb_unit_gcm_regs"):
            if rf.endswith(".txt") or rf.endswith(".xml"):
                sftp.get(BASE + "/sim/vcs_work/log/urg_tb_unit_gcm_regs/" + rf,
                         os.path.join(ARCHIVE, "urg_" + rf))
                log("[DL] urg_" + rf)
    except IOError:
        log("[DL][MISS] urg report")
    sftp.close()
    ssh.close()

    with open(os.path.join(ARCHIVE, "console_summary.log"), "w", encoding="utf-8") as f:
        f.write("\n".join(console_lines) + "\n")
    print("[ARCHIVE] " + ARCHIVE)
    print("RESULT: run=%d lint=%d cov=%d reg=%d" % (c1, c2, c3, c4))


if __name__ == "__main__":
    main()
