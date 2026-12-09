# -*- coding: utf-8 -*-
"""pre-run manifest 记录（D-2026-12-08-7 第 4 条：开跑前锁定全部 RTL/TB md5，仅本地记录）"""
import hashlib, os, datetime, sys

root = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
rtl = ["rtl/sm4_gcm_pkg.sv", "rtl/gcm_ctr/gcm_ctr.sv", "rtl/sm4_key_exp/sm4_key_exp.sv",
       "rtl/sm4_enc_core/sm4_enc_core.sv", "rtl/ghash_core/ghash_core.sv", "rtl/gcm_ctl/gcm_ctl.sv",
       "rtl/gcm_regs/gcm_regs.sv", "rtl/gcm_axis_if/gcm_axis_if.sv", "rtl/gcm_cfg_cdc/gcm_cfg_cdc.sv",
       "rtl/gcm_err_obs/gcm_err_obs.sv", "rtl/sm4_gcm_top/sm4_gcm_top.sv"]
tb = ["tb/common/tb_utils_pkg.sv", "tb/common/golden_file_pkg.sv", "tb/common/ghash_stream_pkg.sv",
      "tb/unit/tb_unit_gcm_ctr.sv", "tb/unit/tb_unit_sm4_key_exp.sv", "tb/unit/tb_unit_sm4_enc_core.sv",
      "tb/unit/tb_unit_ghash_core.sv", "tb/unit/tb_unit_ghash_tag.sv", "tb/unit/tb_unit_gcm_regs.sv",
      "tb/unit/tb_unit_gcm_ctl.sv"]
sim = ["sim/Makefile", "sim/filelist", "sim/regression.list", "sim/synopsys_sim.setup", "sim/dump_fsdb_vcs.tcl"]
lines = []
for rel in rtl + tb + sim:
    p = os.path.join(root, rel.replace("/", os.sep))
    h = hashlib.md5(open(p, "rb").read()).hexdigest()
    lines.append(f"{h}  {rel}")
out = os.path.join(root, "sim", "logs", "manifest_md5_local_pre_20261209.txt")
os.makedirs(os.path.dirname(out), exist_ok=True)
with open(out, "w", encoding="utf-8") as f:
    f.write(f"# pre-run local manifest {datetime.datetime.now().isoformat()} "
            f"git=2b2988cf93ccc37f3dfa55c35e5a9b9ffaf27bbd\n")
    f.write("\n".join(lines) + "\n")
print(f"recorded {len(lines)} files -> {out}")
