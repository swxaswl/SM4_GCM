#!/usr/bin/env python3
# scripts/remote_m6_bubbleless.py —— TC-M6-11~13 零气泡用例 FAIL 基线（服务器 10.10.30.100）
# 任务：DEF-2026-12-08-4（SOP 译码拍收第 2 拍缺口）零气泡激励盲区补用例。
# 流程：上传 tb_unit_gcm_ctl.sv（仅 TB 文件，与小刘 RTL 修复并行不竞争）
#       -> 记录远程 rtl/gcm_ctl/gcm_ctl.sv md5（基线=未修 RTL 身份）
#       -> make run TB=tb_unit_gcm_ctl -> 判定既有 9 用例零回退 + 记录 3 新用例基线
#       -> 打包回传 sim/logs/20261208_m6_bubbleless/（D-2）
# 判定口径：新用例预期 FAIL（DEF-4 现象展示）不算脚本失败；既有 TC-M6-1~9
#   任一 FAIL 或 TB_RESULT 非 PASS 才算回退（脚本非零退出）。
import os, re, sys, tarfile, hashlib, paramiko

HOST, USER = "10.10.30.100", "songwenlong"
PASSWORD = "y"  # doc/server_access.md：paramiko 密码通道，禁公钥
REMOTE = "/home/songwenlong/work/SM4_GCM"
LOCAL  = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
TAG    = "20261208_m6_bubbleless"
LOGDIR = os.path.join(LOCAL, "sim", "logs", TAG)

UPLOAD = [
    "tb/unit/tb_unit_gcm_ctl.sv",
    "sim/Makefile", "sim/filelist", "sim/regression.list",
    "sim/dump_fsdb_vcs.tcl", "sim/synopsys_sim.setup",
]
RTL_BASELINE = "rtl/gcm_ctl/gcm_ctl.sv"   # 只读比对，不上传

def md5_local(path):
    with open(path, "rb") as f:
        return hashlib.md5(f.read()).hexdigest()

def run(ssh, cmd, timeout=1800, logname=None):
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

    # 0) 基线 RTL 身份（只读，不上传——与小刘 DEF-4 修复并行不竞争）
    rc, out = run(ssh, f"md5sum {REMOTE}/{RTL_BASELINE}", timeout=60,
                  logname="console_rtl_baseline_md5.log")
    m = re.search(r"([0-9a-f]{32})", out)
    remote_md5 = m.group(1) if m else "unknown"
    local_md5  = md5_local(os.path.join(LOCAL, RTL_BASELINE))
    rtl_same = (remote_md5 == local_md5)
    print(f"[RTL-BASELINE] remote={remote_md5} local={local_md5} same={rtl_same}")

    # 1) 上传 TB（仅 TB 文件 + sim 基建）
    dirs = sorted({f"{REMOTE}/{os.path.dirname(rel)}" for rel in UPLOAD})
    run(ssh, "mkdir -p " + " ".join(dirs), timeout=120)
    sftp = ssh.open_sftp()
    for rel in UPLOAD:
        sftp.put(os.path.join(LOCAL, rel), f"{REMOTE}/{rel}")
        print(f"[UPLOAD] {rel} ok")
    sftp.close()

    # 2) 编译+仿真+判定
    rc, out = run(ssh, f"cd {REMOTE}/sim && make clean && make run TB=tb_unit_gcm_ctl 2>&1 | tail -n 120",
                  logname="console_m6_bubbleless_run.log")
    if "Error-" in out or "error:" in out.lower():
        print("[GATE] compile/elab error -> abort")
        ssh.close()
        sys.exit(1)

    # 3) 回传完整仿真日志并解析
    sftp = ssh.open_sftp()
    sftp.get(f"{REMOTE}/sim/vcs_work/log/simv_tb_unit_gcm_ctl.log",
             os.path.join(LOGDIR, "simv_tb_unit_gcm_ctl.log"))
    sftp.close()
    with open(os.path.join(LOGDIR, "simv_tb_unit_gcm_ctl.log"), encoding="utf-8",
              errors="replace") as f:
        simlog = f.read()

    tc_lines = re.findall(r"^TC-M6-\d+[^\n]*", simlog, re.M)
    warn_lines = re.findall(r"^\[TB-WARN\][^\n]*", simlog, re.M)
    tb_result = re.findall(r"^TB_RESULT:[^\n]*", simlog, re.M)
    bubble_result = re.findall(r"^BUBBLELESS_RESULT:[^\n]*", simlog, re.M)

    # 既有用例回归门（TC-M6-1~9 必须 PASS；TC-M6-10 为 observe-only 不判）
    legacy_ok, legacy_state = True, {}
    for n in range(1, 10):
        mm = re.search(rf"^TC-M6-{n}: (\S+)", simlog, re.M)
        st = mm.group(1) if mm else "MISSING"
        legacy_state[f"TC-M6-{n}"] = st
        if st != "PASS":
            legacy_ok = False

    # 新用例基线（预期 FAIL=DEF-4 现象；修复后转 PASS）
    new_state = {}
    for n in (11, 12, 13):
        mm = re.search(rf"^TC-M6-{n}: (\S+) \[OBSERVED[^\n]*", simlog, re.M)
        new_state[f"TC-M6-{n}"] = mm.group(1) if mm else "MISSING"
    bubble_pass = bool(bubble_result) and "PASS" in bubble_result[0]

    # 4) 归档（D-2）
    run(ssh, f"cd {REMOTE}/sim && rm -rf /tmp/{TAG}_arch && mkdir -p /tmp/{TAG}_arch && "
             f"cp vcs_work/log/simv_tb_unit_gcm_ctl.log vcs_work/log/vlogan_*.log "
             f"vcs_work/log/vcs_tb_unit_gcm_ctl.log /tmp/{TAG}_arch/ 2>/dev/null; "
             f"cd /tmp && tar czf {TAG}.tgz {TAG}_arch", logname="console_archive.log")
    sftp = ssh.open_sftp()
    sftp.get(f"/tmp/{TAG}.tgz", os.path.join(LOGDIR, f"{TAG}.tgz"))
    sftp.close()
    with tarfile.open(os.path.join(LOGDIR, f"{TAG}.tgz")) as t:
        t.extractall(LOGDIR)
    ssh.close()

    # 5) 汇总
    summary = []
    summary.append("==== TC-M6-11~13 零气泡用例基线（DEF-2026-12-08-4）====")
    summary.append(f"RTL baseline: remote_md5={remote_md5} local_md5={local_md5} same={rtl_same}")
    summary.append("-- 既有用例（回归门，须全 PASS）--")
    for k, v in legacy_state.items():
        summary.append(f"  {k}: {v}")
    summary.append("-- 新用例（预期 FAIL=DEF-4 基线现象，修复后转 PASS）--")
    for k, v in new_state.items():
        summary.append(f"  {k}: {v}")
    summary.append(f"  {' '.join(tb_result)}")
    summary.append(f"  {' '.join(bubble_result)}")
    summary.append(f"-- TB-WARN（tready 超时/堵死证据）: {len(warn_lines)} 条 --")
    summary += ["  " + w for w in warn_lines[:10]]
    verdict = "LEGACY-OK" if legacy_ok else "LEGACY-REGRESSION"
    summary.append(f"VERDICT: {verdict} | BUBBLELESS: {'PASS' if bubble_pass else 'FAIL(=预期基线)' if legacy_ok else 'N/A'}")
    txt = "\n".join(summary)
    print(txt)
    with open(os.path.join(LOGDIR, "summary.txt"), "w", encoding="utf-8") as f:
        f.write(txt + "\n" + "\n---- 完整 TC 行 ----\n" + "\n".join(tc_lines) + "\n")

    sys.exit(0 if legacy_ok else 1)

if __name__ == "__main__":
    main()
