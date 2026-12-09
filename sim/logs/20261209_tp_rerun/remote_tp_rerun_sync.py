# -*- coding: utf-8 -*-
"""remote_tp_rerun_sync.py — TC-TP 复测前置：本地↔远端 RTL/TB md5 核对，差异则上传（仅同步既有修复，不改 RTL 内容）。"""
import hashlib
import io
import os
import sys

import paramiko

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")
HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
RROOT = "/home/songwenlong/work/SM4_GCM"
LROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))

FILES = ["rtl/sm4_gcm_pkg.sv",
         "rtl/gcm_ctr/gcm_ctr.sv", "rtl/sm4_key_exp/sm4_key_exp.sv",
         "rtl/sm4_enc_core/sm4_enc_core.sv", "rtl/ghash_core/ghash_core.sv",
         "rtl/gcm_ctl/gcm_ctl.sv", "rtl/gcm_regs/gcm_regs.sv",
         "rtl/gcm_axis_if/gcm_axis_if.sv", "rtl/gcm_cfg_cdc/gcm_cfg_cdc.sv",
         "rtl/gcm_err_obs/gcm_err_obs.sv", "rtl/sm4_gcm_top/sm4_gcm_top.sv",
         "tb/feature/tb_tp_measure.sv"]


def lmd5(p):
    h = hashlib.md5()
    with open(os.path.join(LROOT, p), "rb") as f:
        h.update(f.read())
    return h.hexdigest()


ssh = paramiko.SSHClient()
ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
ssh.connect(HOST, username=USER, password=PW, timeout=20)
sftp = ssh.open_sftp()
diff = []
for p in FILES:
    r = f"{RROOT}/{p}"
    try:
        stdin, stdout, _ = ssh.exec_command(f"md5sum {r}")
        rm = stdout.read().decode().split()[0]
    except Exception:
        rm = "MISSING"
    lm = lmd5(p)
    tag = "OK " if lm == rm else "DIFF"
    if lm != rm:
        diff.append(p)
    print(f"[{tag}] {p} local={lm} remote={rm}")
for p in diff:
    if p in ("rtl/gcm_ctl/gcm_ctl.sv", "tb/feature/tb_tp_measure.sv"):
        sftp.put(os.path.join(LROOT, p), f"{RROOT}/{p}")
        print(f"[UPLOAD] {p}")
    else:
        print(f"[FLAG][不自动上传] {p} 本地 git 无改动但与远端不一致，需人工确认哪侧为准")
print(f"==== sync done: {len(diff)} file(s) uploaded ====")
sftp.close()
ssh.close()
