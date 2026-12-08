#!/usr/bin/env python3
# scripts/remote_m6_gcm_ctl_tb.py —— M6 TC-M6-1~8 实证远程回归（服务器 10.10.30.100）
# 流程：上传 RTL/TB/sim 基建 -> make run TB=tb_unit_gcm_ctl -> make regression(7)
#       -> make lint -> make coverage(TB=tb_unit_gcm_ctl) -> 打包回传 sim/logs/20261207_m6/
import os, sys, tarfile, paramiko

HOST, USER = "10.10.30.100", "songwenlong"
PASSWORD = "y"  # doc/server_access.md（git c3238a1 明文版）：paramiko 密码通道，禁公钥
REMOTE = "/home/songwenlong/work/SM4_GCM"
LOCAL  = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
LOGDIR = os.path.join(LOCAL, "sim", "logs", "20261208_m6")

UPLOAD = [
    "rtl/sm4_gcm_pkg.sv", "rtl/gcm_ctl/gcm_ctl.sv", "rtl/gcm_ctr/gcm_ctr.sv",
    "rtl/sm4_key_exp/sm4_key_exp.sv", "rtl/sm4_enc_core/sm4_enc_core.sv",
    "rtl/ghash_core/ghash_core.sv", "rtl/gcm_regs/gcm_regs.sv",
    "tb/common/tb_utils_pkg.sv", "tb/common/golden_file_pkg.sv",
    "tb/common/ghash_stream_pkg.sv",
    "tb/unit/tb_unit_gcm_ctr.sv", "tb/unit/tb_unit_sm4_key_exp.sv",
    "tb/unit/tb_unit_sm4_enc_core.sv", "tb/unit/tb_unit_ghash_core.sv",
    "tb/unit/tb_unit_ghash_tag.sv", "tb/unit/tb_unit_gcm_regs.sv",
    "tb/unit/tb_unit_gcm_ctl.sv",
    "sim/Makefile", "sim/filelist", "sim/regression.list",
    "sim/dump_fsdb_vcs.tcl", "sim/synopsys_sim.setup",
]

def run(ssh, cmd, timeout=1800, logname=None):
    # 沿 M4 脚本约定：bash -lc + source 工具环境（lessons_learned 2026-12-07）
    full = f"bash -lc 'source /opt/tools/synopsys/env.sh 2>/dev/null; {cmd}'"
    print(f"[CMD] {cmd}")
    stdin, stdout, stderr = ssh.exec_command(full, timeout=timeout)
    out = stdout.read().decode(errors="replace")
    rc = stdout.channel.recv_exit_status()
    print(out[-3000:])
    if logname:
        with open(os.path.join(LOGDIR, logname), "w", encoding="utf-8") as f:
            f.write(out)
    print(f"[EXIT] rc={rc}")
    return rc, out

def main():
    os.makedirs(LOGDIR, exist_ok=True)
    ssh = paramiko.SSHClient()
    ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    ssh.connect(HOST, username=USER, password=PASSWORD, timeout=20)
    dirs = sorted({f"{REMOTE}/{os.path.dirname(rel)}" for rel in UPLOAD})
    run(ssh, "mkdir -p " + " ".join(dirs), timeout=120)
    sftp = ssh.open_sftp()
    for rel in UPLOAD:
        sftp.put(os.path.join(LOCAL, rel), f"{REMOTE}/{rel}")
        print(f"[UPLOAD] {rel} ok")
    sftp.close()

    results = {}
    rc, out = run(ssh, f"cd {REMOTE}/sim && make clean && make run TB=tb_unit_gcm_ctl 2>&1 | tail -n 60",
                  logname="console_m6_run.log")
    results["tb_unit_gcm_ctl"] = ("TB_RESULT: PASS" in out, out)
    if "Error-" in out or "error:" in out.lower():
        print("[GATE] compile/elab error -> abort before regression")
        ssh.close()
        for k, (ok, _) in results.items():
            print(f"  {k}: {'PASS' if ok else 'FAIL'}")
        sys.exit(1)

    rc, out = run(ssh, f"cd {REMOTE}/sim && make regression 2>&1 | tail -n 30",
                  logname="console_regression.log")
    results["regression"] = (rc == 0 and "fail=0" in out, out)

    rc, out = run(ssh, f"cd {REMOTE}/sim && make lint 2>&1 | tail -n 30",
                  logname="console_lint.log", timeout=600)
    results["lint"] = (rc == 0, out)

    rc, out = run(ssh, f"cd {REMOTE}/sim && make coverage TB=tb_unit_gcm_ctl 2>&1 | tail -n 40",
                  logname="console_coverage.log")
    results["coverage"] = (rc == 0 and "[COVERAGE]" in out, out)

    # 归档回传
    run(ssh, f"cd {REMOTE}/sim && rm -rf /tmp/m6_arch && mkdir -p /tmp/m6_arch && "
             f"cp vcs_work/log/simv_tb_unit_gcm_ctl.log vcs_work/log/reg_*.log "
             f"vcs_work/log/vlogan_*.log vcs_work/log/vcs_tb_unit_gcm_ctl.log "
             f"vcs_work/log/urg_tb_unit_gcm_ctl/dashboard.txt "
             f"vcs_work/log/urg_tb_unit_gcm_ctl/hierarchy.txt /tmp/m6_arch/ 2>/dev/null; "
             f"cd /tmp && tar czf m6_arch.tgz m6_arch", logname="console_archive.log")
    sftp = ssh.open_sftp()
    sftp.get("/tmp/m6_arch.tgz", os.path.join(LOGDIR, "20261208_m6.tgz"))
    sftp.close()
    with tarfile.open(os.path.join(LOGDIR, "20261208_m6.tgz")) as t:
        t.extractall(LOGDIR)
    ssh.close()

    print("==== SUMMARY ====")
    allok = True
    for k, (ok, _) in results.items():
        print(f"  {k}: {'PASS' if ok else 'FAIL'}")
        allok &= ok
    print("OVERALL:", "PASS" if allok else "FAIL")
    sys.exit(0 if allok else 1)

if __name__ == "__main__":
    main()
