# -*- coding: utf-8 -*-
"""remote_tp_final.py — D-2026-12-09-22 性能复测（GCM 域双断点修复后出数）

流程：md5 同步（gcm_ctl.sv 新修复 + tb_tp_measure.sv）-> make 重编（TP_PROBE 打点不启用，
纯测量）-> FIXED/RANDOM × PHASES=ABC × PPS=300 并行实测 -> 无 TP-MEAS 则 PPS=2/ABCD
回退出数（记录参数）-> byp 域现状顺带（不判 FAIL）-> 全日志回传 sim/logs/20261209_tp_final/。
红线：判据零改动、数值如实、RTL 零改动（仅同步既有修复）、TB 打点关闭、失败 2 次即停。
"""
import hashlib
import io
import os
import shlex
import sys

import paramiko

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")
HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
RROOT = "/home/songwenlong/work/SM4_GCM"
LROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
ARCH = os.path.abspath(os.path.dirname(__file__))

ssh = paramiko.SSHClient()
ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
ssh.connect(HOST, username=USER, password=PW, timeout=20)
sftp = ssh.open_sftp()


def run(cmd, timeout=2700, show=3500):
    print(f">>> {cmd}", flush=True)
    stdin, stdout, stderr = ssh.exec_command("bash -lc " + shlex.quote(cmd), timeout=timeout)
    out = stdout.read().decode("utf-8", "replace")
    err = stderr.read().decode("utf-8", "replace")
    rc = stdout.channel.recv_exit_status()
    print(out[-show:], flush=True)
    if err.strip():
        print("[STDERR]", err[-1200:], flush=True)
    print(f"[RC] {rc}", flush=True)
    return out, err, rc


def lmd5(p):
    h = hashlib.md5()
    with open(os.path.join(LROOT, p), "rb") as f:
        h.update(f.read())
    return h.hexdigest()


os.makedirs(ARCH, exist_ok=True)
_m = ssh.exec_command(f"mkdir -p {RROOT}/tb/feature {RROOT}/sim/vcs_work/log "
                      f"{RROOT}/sim/run_tp_final/fixed {RROOT}/sim/run_tp_final/random "
                      f"{RROOT}/sim/run_tp_final/byp")
_m[1].channel.recv_exit_status()

# ---- 1) md5 同步：gcm_ctl.sv（双断点修复）+ tb_tp_measure.sv，差异才上传（同步既有修复，不改内容）----
for p in ("rtl/gcm_ctl/gcm_ctl.sv", "tb/feature/tb_tp_measure.sv"):
    stdin, stdout, _ = ssh.exec_command(f"md5sum {RROOT}/{p}")
    rm = stdout.read().decode().split()[0]
    lm = lmd5(p)
    if lm != rm:
        sftp.put(os.path.join(LROOT, p), f"{RROOT}/{p}")
        print(f"[SYNC][UPLOAD] {p} local={lm} remote={rm}", flush=True)
    else:
        print(f"[SYNC][OK] {p} md5={lm}", flush=True)

# ---- 2) 重编（lib_rtl 全量重分析含 gcm_ctl.sv 新修复；+TP_PROBE 是运行时 plusarg，不传即关闭）----
mk_ok = False
for attempt in (1, 2):
    out, _, rc = run(f"cd {RROOT}/sim && source /opt/tools/synopsys/env.sh 2>/dev/null; "
                     f"make flists run_analysis run_elaboration TB=tb_tp_measure 2>&1 | "
                     f"tee vcs_work/log/tp_final_make.log | tail -12; "
                     f"echo MAKE_RC=${{PIPESTATUS[0]}}", timeout=1800)
    if "MAKE_RC=0" in out:
        mk_ok = True
        print(f"[MAKE] OK attempt={attempt}", flush=True)
        break
    print(f"[MAKE][FAIL] attempt={attempt}", flush=True)
if not mk_ok:
    print("[STOP] 重编连续失败 2 次，按停滞纪律停止", flush=True)
    sftp.get(f"{RROOT}/sim/vcs_work/log/tp_final_make.log", os.path.join(ARCH, "tp_final_make.log"))
    sftp.close()
    ssh.close()
    sys.exit(2)

GREP = ("TP-MEAS|TESTCASE|XOR|TP-SUMMARY|TP-WARN|TP-TIMEOUT|TB_RESULT|HB|PHASE|"
        "ERR-PULSE|FD-CONSIST|====")


# ---- 3) 主测量：FIXED/RANDOM × +TP_PHASES=ABC +TP_PPS=300（恢复命令原文），并行 ----
def sim_cmd(dist, phases, pps, extra, log, cwd):
    return (f"( cd {RROOT}/sim/run_tp_final/{cwd} && "
            f"../../vcs_work/simv_tb_tp_measure +TP_DIST={dist} +TP_SEED=1 "
            f"+TP_PHASES={phases} +TP_PPS={pps} {extra}-l {log} > console.txt 2>&1 )")


par = (f"cd {RROOT}/sim && "
       f"{sim_cmd('FIXED', 'ABC', 300, '', 'tp_final_FIXED_pps300.log', 'fixed')} & "
       f"{sim_cmd('RANDOM', 'ABC', 300, '', 'tp_final_RANDOM_pps300.log', 'random')} & "
       f"wait; echo ALL_DONE")
run(par, timeout=2700, show=500)


# ---- 4) 检查 TP-MEAS；缺失则 PPS=2/ABCD 回退出数（上轮验证过的 +TP_PPS=2 +TP_PPS_GAP=2）----
def has_meas(f):
    _, o, _ = run(f"grep -c 'TP-MEAS' {RROOT}/sim/run_tp_final/{f} 2>/dev/null || true",
                  timeout=60, show=100)
    lines = [x.strip() for x in o.strip().splitlines() if x.strip()]
    return bool(lines) and lines[-1].isdigit() and int(lines[-1]) > 0


used_fallback = {"FIXED": False, "RANDOM": False}
for dist, cur in (("FIXED", "tp_final_FIXED_pps300.log"), ("RANDOM", "tp_final_RANDOM_pps300.log")):
    if not has_meas(cur):
        used_fallback[dist] = True
        fb = f"tp_final_{dist}_pps2_abcd.log"
        cwd = dist.lower()
        print(f"[FALLBACK] {dist} PPS=300 无 TP-MEAS，改 +TP_PPS=2 +TP_PPS_GAP=2 +TP_PHASES=ABCD",
              flush=True)
        run(sim_cmd(dist, "ABCD", 2, "+TP_PPS_GAP=2 ", fb, cwd), timeout=2400, show=400)

# ---- 5) byp 域现状顺带（不判 FAIL，DEF-2026-12-09-3 已知）----
run(sim_cmd("FIXED", "A", 2, "+TP_BYPASS ", "tp_final_byp_smoke.log", "byp"),
    timeout=900, show=600)

# ---- 6) 日志回传 ----
fetch = ["fixed/tp_final_FIXED_pps300.log", "random/tp_final_RANDOM_pps300.log",
         "fixed/console.txt", "random/console.txt", "byp/tp_final_byp_smoke.log",
         "fixed/tp_final_FIXED_pps2_abcd.log", "random/tp_final_RANDOM_pps2_abcd.log"]
for rel in fetch:
    remote = f"{RROOT}/sim/run_tp_final/{rel}"
    try:
        sftp.get(remote, os.path.join(ARCH, os.path.basename(rel)))
        print(f"[SFTP] <- {rel}", flush=True)
    except Exception as e:  # noqa: BLE001
        print(f"[SFTP][WARN] {rel}: {e}", flush=True)
try:
    sftp.get(f"{RROOT}/sim/vcs_work/log/tp_final_make.log", os.path.join(ARCH, "tp_final_make.log"))
except Exception as e:  # noqa: BLE001
    print(f"[SFTP][WARN] make.log: {e}", flush=True)

# 摘要输出
for rel in ("fixed/tp_final_FIXED_pps300.log", "random/tp_final_RANDOM_pps300.log",
            "fixed/tp_final_FIXED_pps2_abcd.log", "random/tp_final_RANDOM_pps2_abcd.log",
            "byp/tp_final_byp_smoke.log"):
    remote = f"{RROOT}/sim/run_tp_final/{rel}"
    run(f"if [ -f {remote} ]; then echo '== {rel} =='; "
        f"grep -E '{GREP}' {remote} | tail -25; "
        f"echo XOR_FAIL_CNT=$(grep -c 'XOR-FAIL' {remote}); "
        f"echo HB_LAST=$(grep '\\[HB\\]' {remote} | tail -2 | tr '\\n' '|'); fi",
        timeout=120, show=3000)

sftp.close()
ssh.close()
print(f"==== remote_tp_final done fallback={used_fallback} ====", flush=True)
