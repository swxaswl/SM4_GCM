# -*- coding: utf-8 -*-
"""DEF-2026-12-07-1 回归关闭复跑 TC-INFR-1（10.10.30.100，VCS V-2023.12-SP1）
与首轮 scripts/remote_dut_smoke.py 完全同流程同激励同判据；唯一差异：
归档目录 sim/logs/20261207_tb_unit_gcm_ctr_fix/（首轮归档保留不覆盖）。
流程：上传 TB/RTL/sim 框架 -> make run COV=1 -> make lint -> urg 双 vdb -> 归档
凭据：doc/server_access.md（paramiko 密码通道，lessons_learned #1 禁公钥）
红线：不改 RTL；不改 TB 判据；仿真产物只在 sim/（logs/ 归属按 D-2026-12-07-2）
"""
import os
import sys
import paramiko

sys.stdout.reconfigure(encoding="utf-8", errors="replace")
sys.stderr.reconfigure(encoding="utf-8", errors="replace")

HOST = "10.10.30.100"
USER = "songwenlong"
PW = "y"
BASE = "/home/songwenlong/work/SM4_GCM"
LOCAL_ROOT = r"D:\DeepSeekWork\SM4_GCM"
DATE = "20261207"
TB = "tb_unit_gcm_ctr"
LOGDIR = "logs/%s_%s_fix" % (DATE, TB)

UPLOAD = [
    ("rtl/sm4_gcm_pkg.sv", "rtl/sm4_gcm_pkg.sv"),
    ("rtl/gcm_ctr/gcm_ctr.sv", "rtl/gcm_ctr/gcm_ctr.sv"),
    ("sim/Makefile", "sim/Makefile"),
    ("sim/filelist", "sim/filelist"),
    ("sim/synopsys_sim.setup", "sim/synopsys_sim.setup"),
    ("sim/dump_fsdb_vcs.tcl", "sim/dump_fsdb_vcs.tcl"),
    ("sim/regression.list", "sim/regression.list"),
    ("tb/common/tb_utils_pkg.sv", "tb/common/tb_utils_pkg.sv"),
    ("tb/common/golden_file_pkg.sv", "tb/common/golden_file_pkg.sv"),
    ("tb/unit/tb_unit_gcm_ctr.sv", "tb/unit/tb_unit_gcm_ctr.sv"),
]


def run(ssh, cmd, timeout=900):
    _, stdout, stderr = ssh.exec_command(cmd, timeout=timeout)
    out = stdout.read().decode("utf-8", "replace")
    err = stderr.read().decode("utf-8", "replace")
    code = stdout.channel.recv_exit_status()
    return code, out, err


def main():
    ssh = paramiko.SSHClient()
    ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    ssh.connect(HOST, username=USER, password=PW, timeout=20)

    # ---- 1) 上传 ----
    sftp = ssh.open_sftp()
    for lf, rf in UPLOAD:
        rl = BASE + "/" + rf
        run(ssh, "mkdir -p " + os.path.dirname(rl))
        sftp.put(os.path.join(LOCAL_ROOT, lf), rl)
        print("[UPLOAD]", rf, "ok")
    sftp.close()

    src = "source /opt/tools/synopsys/env.sh >/dev/null 2>&1"

    # ---- 2) make run COV=1（analysis->elab->sim->judge，-cm line+cond+branch+fsm+tgl）----
    code, out, err = run(ssh, "bash -lc '%s; cd %s/sim && make run COV=1 TB=%s; echo MAKE_RUN_EXIT=$?'" % (src, BASE, TB))
    print("[MAKE_RUN] ssh exit=%d" % code)
    print(out)
    if err.strip():
        print("[MAKE_RUN-STDERR]", err[:2000])

    # ---- 3) make lint（verilator 优先、svlint 兜底）----
    code, out, err = run(ssh, "bash -lc '%s; cd %s/sim && make lint > vcs_work/log/lint_m4.log 2>&1; echo LINT_EXIT=$?; echo ---LINT_LOG---; cat vcs_work/log/lint_m4.log'" % (src, BASE))
    print("[LINT] ssh exit=%d" % code)
    print(out)
    if err.strip():
        print("[LINT-STDERR]", err[:2000])

    # ---- 4) 覆盖率：make run COV=1 已跑；make coverage（urg 双 vdb）——
    #     服务器 urg 包装脚本的 arch 探测（vcs -location）在 Ubuntu 22.04 失败，
    #     直调真实二进制 urg1 + LD_LIBRARY_PATH（工具能力结论见 lint/报告）。
    code, out, err = run(ssh, (
        "bash -lc '%s; cd %s/sim && export VCS_HOME=/opt/synopsys2023/vcs/vcs/V-2023.12-SP1 && "
        "export LD_LIBRARY_PATH=$VCS_HOME/linux64/lib:$LD_LIBRARY_PATH && "
        "make coverage TB=%s URG=$VCS_HOME/linux64/bin/urg1 > vcs_work/log/urg_run.log 2>&1; echo URG_EXIT=$?; "
        "echo ---URG_LOG_TAIL---; tail -n 40 vcs_work/log/urg_run.log'"
    ) % (src, BASE, TB))
    print("[URG] ssh exit=%d" % code)
    print(out[-5000:])
    if err.strip():
        print("[URG-STDERR]", err[:2000])

    # ---- 5) 归档 sim/logs/{date}_{TB}/（D-2026-12-07-2）----
    code, out, err = run(ssh, (
        "bash -lc 'cd %s/sim && mkdir -p %s && "
        "cp -f vcs_work/log/vlogan_lib_rtl.log vcs_work/log/vlogan_lib_tb.log "
        "vcs_work/log/vcs_%s.log vcs_work/log/simv_%s.log vcs_work/log/lint_m4.log %s/ 2>/dev/null; "
        "cp -rf vcs_work/log/urg_%s %s/urg_report 2>/dev/null; "
        "echo ARCHIVE_EXIT=$?; ls -la %s/'"
    ) % (BASE, LOGDIR, TB, TB, LOGDIR, TB, LOGDIR, LOGDIR))
    print("[ARCHIVE]", out)

    # ---- 6) 关键摘要 ----
    code, out, err = run(ssh, (
        "bash -lc 'cd %s/sim && "
        "echo ===VLOGAN_ERR===; grep -c \"Error-\\[\" vcs_work/log/vlogan_lib_rtl.log vcs_work/log/vlogan_lib_tb.log; "
        "echo ===VERILATOR_VER===; verilator --version; "
        "echo ===TESTCASES===; grep -E \"^\\[TESTCASE\\]|MISMATCH_COUNT|TB_RESULT|ALL TESTS\" vcs_work/log/simv_%s.log; "
        "echo ===SMOKE_SUM===; grep -cE \"^\\[SMOKE\\]\\[MISMATCH\\]\" vcs_work/log/simv_%s.log; "
        "echo ===COV_SUMMARY===; sed -n \"1,50p\" vcs_work/log/urg_%s/report.txt 2>/dev/null'"
    ) % (BASE, TB, TB, TB))
    print("[SUMMARY]", out)

    # ---- 7) 回传归档日志到本地 sim/logs/ ----
    sftp = ssh.open_sftp()
    local_dir = os.path.join(LOCAL_ROOT, "sim", LOGDIR.replace("/", os.sep))
    os.makedirs(local_dir, exist_ok=True)

    def pull(remote_rel):
        try:
            sftp.get(BASE + "/sim/" + remote_rel, os.path.join(local_dir, os.path.basename(remote_rel)))
            print("[PULL]", remote_rel)
        except IOError as e:
            print("[PULL][MISS]", remote_rel, e)

    for f in ["vlogan_lib_rtl.log", "vlogan_lib_tb.log", "vcs_%s.log" % TB,
              "simv_%s.log" % TB, "lint_m4.log"]:
        pull("%s/%s" % (LOGDIR, f))
    try:
        for f in sftp.listdir(BASE + "/sim/" + LOGDIR + "/urg_report"):
            pull("%s/urg_report/%s" % (LOGDIR, f))
    except IOError as e:
        print("[PULL][MISS] urg_report", e)
    sftp.close()
    ssh.close()


if __name__ == "__main__":
    main()
