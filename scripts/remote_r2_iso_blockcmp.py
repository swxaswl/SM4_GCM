# -*- coding: utf-8 -*-
"""remote_r2_iso_blockcmp.py — R2 三方块流对拍·隔离构建版（D-2026-12-10-19 经理裁决）

隔离构建破局：不等 urt2.flag，不写 vcs_work/、lib_rtl/、lib_tb/ 等运行中产物。
  - 构建根 RROOT/r2_iso（全新目录），vlogan -work lib_rtl_r2 / lib_tb_r2
  - simv_r2 + 独立 csrc_r2/log/ 运行目录，def3_probe.log 落 r2_iso/
  - TB 探针版拷贝到 r2_iso/tb/（不写共享 tb/feature/）；RTL/TB-common 只读引用
  - TB=tb_tp_measure + TP_PHASES=AB +TP_PPS=2 +TP_PROBE（A=ENC 捕获 capA，B=DEC 回放）
"""
import io, os, shlex, sys, hashlib
import paramiko

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")
HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
RROOT = "/home/songwenlong/work/SM4_GCM"
ISO = f"{RROOT}/r2_iso"
LROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
ARCH = os.path.join(LROOT, "sim", "logs", "20261210_r2_blockcmp")

ssh = paramiko.SSHClient()
ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
ssh.connect(HOST, username=USER, password=PW, timeout=20)
sftp = ssh.open_sftp()


def run(cmd, timeout=1800, quiet_tail=6000):
    print(f">>> {cmd}")
    _, stdout, stderr = ssh.exec_command("bash -lc " + shlex.quote(cmd), timeout=timeout)
    out = stdout.read().decode("utf-8", "replace")
    err = stderr.read().decode("utf-8", "replace")
    if quiet_tail:
        print(out[-quiet_tail:])
    if err.strip():
        print("[STDERR]", err[-800:])
    return out, err


os.makedirs(ARCH, exist_ok=True)

# 0) 隔离目录 + TB 探针版拷贝（零触碰共享路径）
run(f"mkdir -p {ISO}/tb {ISO}/log {ISO}/run", quiet_tail=0)
lpath = os.path.join(LROOT, "tb", "feature", "tb_tp_measure.sv")
sftp.put(lpath, f"{ISO}/tb/tb_tp_measure.sv")
print("[SFTP] tb_tp_measure.sv -> r2_iso/tb/")

# 0b) RTL 只读 md5 记录
import json
rtl_rec = ["rtl/ghash_core/ghash_core.sv", "rtl/gcm_ctl/gcm_ctl.sv", "rtl/gcm_ctr/gcm_ctr.sv"]
rtl_md5 = {}
for rrel in rtl_rec:
    lp = os.path.join(LROOT, rrel.replace("/", os.sep))
    loc = hashlib.md5(open(lp, "rb").read()).hexdigest()
    _, o, _ = ssh.exec_command(f"md5sum {RROOT}/{rrel} | cut -d' ' -f1", timeout=30)
    rem = o.read().decode().strip()
    rtl_md5[rrel] = {"local": loc[:8], "remote": rem[:8], "match": loc == rem}
    print(f"[RTL-{('OK' if loc == rem else 'DIFF')}] {rrel} {loc[:8]}/{rem[:8]}")
json.dump(rtl_md5, open(os.path.join(ARCH, "rtl_md5_iso.json"), "w"), indent=1)

# 1) 生成隔离 flist（绝对路径，只读引用 RROOT）+ synopsys_sim.setup（库映射 r2_iso 本地）
rtl_files = ["rtl/sm4_gcm_pkg.sv", "rtl/gcm_ctr/gcm_ctr.sv", "rtl/sm4_key_exp/sm4_key_exp.sv",
             "rtl/sm4_enc_core/sm4_enc_core.sv", "rtl/ghash_core/ghash_core.sv",
             "rtl/gcm_ctl/gcm_ctl.sv", "rtl/gcm_regs/gcm_regs.sv",
             "rtl/gcm_axis_if/gcm_axis_if.sv", "rtl/gcm_cfg_cdc/gcm_cfg_cdc.sv",
             "rtl/gcm_err_obs/gcm_err_obs.sv", "rtl/sm4_gcm_top/sm4_gcm_top.sv"]
tb_files = ["tb/common/tb_utils_pkg.sv", "tb/common/golden_file_pkg.sv",
            "tb/common/ghash_stream_pkg.sv", "r2_iso/tb/tb_tp_measure.sv"]
fl_rtl = "\n".join(f"{RROOT}/{p}" for p in rtl_files)
fl_tb = "\n".join(f"{RROOT}/{p}" for p in tb_files)
sftp.open(f"{ISO}/flist_rtl_r2.f", "w").write(fl_rtl + "\n")
sftp.open(f"{ISO}/flist_tb_r2.f", "w").write(fl_tb + "\n")
sftp.open(f"{ISO}/synopsys_sim.setup", "w").write(
    "lib_rtl_r2 : ./lib_rtl_r2\nlib_tb_r2  : ./lib_tb_r2\n")
print("[GEN] flists + synopsys_sim.setup")

# 2) vlogan 隔离分析（独立库名/目录）
run(f"cd {ISO} && source /opt/tools/synopsys/env.sh 2>/dev/null; "
    f"vlogan -full64 -sverilog -timescale=1ns/1ps -kdb -work lib_rtl_r2 "
    f"-f flist_rtl_r2.f -l log/vlogan_rtl_r2.log 2>&1 | tail -15", timeout=1800)
run(f"cd {ISO} && source /opt/tools/synopsys/env.sh 2>/dev/null; "
    f"vlogan -full64 -sverilog -timescale=1ns/1ps -kdb -work lib_tb_r2 "
    f"-f flist_tb_r2.f -l log/vlogan_tb_r2.log 2>&1 | tail -15", timeout=1800)

# 3) vcs 独立 elaboration（simv_r2 + csrc_r2，ICPD 类错误在此拦截）
o, _ = run(f"cd {ISO} && source /opt/tools/synopsys/env.sh 2>/dev/null; "
           f"vcs -full64 -sverilog -timescale=1ns/1ps -kdb -debug_access+r "
           f"-LDFLAGS \"-Wl,-E\" -top tb_tp_measure -o simv_r2 -Mdir=csrc_r2 "
           f"-l log/vcs_r2.log 2>&1 | tail -20", timeout=3600)
if "Error-" in o or "error" in o.lower():
    print("[VCS][WARN] 见上方输出，检查 log/vcs_r2.log")

# 4) 短测：PPS=2 +PHASES=AB（A 捕获 capA + E 侧；B 回放 = D 侧）+TP_PROBE
run(f"cd {ISO}/run && source /opt/tools/synopsys/env.sh 2>/dev/null; "
    f"../simv_r2 +TP_DIST=FIXED +TP_SEED=1 +TP_PHASES=AB +TP_PPS=2 +TP_PROBE "
    f"-l run_r2.log 2>&1 | "
    f"grep -E 'TB_TP_MEASURE|PHASE|TP-MEAS|XOR|dec_done|TP-TIMEOUT|TP-SUMMARY|TB_RESULT|ERR-PULSE|Error' | tail -40",
    timeout=1200)

# 5) 回传：探针 log（含 [GBLK]/[COUT]）+ 运行 log（含 [AXI-WR] 实录）
for rrel, lrel in [("r2_iso/run/def3_probe.log", "r2_blockcmp_probe.log"),
                   ("r2_iso/run/run_r2.log", "r2_blockcmp_run.log"),
                   ("r2_iso/log/vcs_r2.log", "vcs_r2_elab.log")]:
    try:
        sftp.get(f"{RROOT}/{rrel}", os.path.join(ARCH, lrel))
        print(f"[SFTP] <- {rrel}")
    except Exception as e:
        print(f"[SFTP][WARN] {rrel}: {e}")

# 6) 速核计数
run(f"grep -c '\\[GBLK\\] side=E' {ISO}/run/def3_probe.log; "
    f"grep -c '\\[GBLK\\] side=D' {ISO}/run/def3_probe.log; "
    f"grep -c '\\[COUT\\]' {ISO}/run/def3_probe.log; "
    f"grep -E 'XOR-CHK|TB_RESULT|TP-TIMEOUT' {ISO}/run/run_r2.log | tail -6", timeout=120)

sftp.close()
ssh.close()
print("==== r2_iso_blockcmp done ====")
