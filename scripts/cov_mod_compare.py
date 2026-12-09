# -*- coding: utf-8 -*-
"""DUT 模块级 before/after 对照（ghash_core/gcm_regs/gcm_ctr/sm4_key_exp）。"""
import io
import os
import re
import sys

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")
LROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
MODS = [r"\LIB_RTL.ghash_core", r"\LIB_RTL.gcm_regs", r"\LIB_RTL.gcm_ctr",
        r"\LIB_RTL.sm4_key_exp"]
HDR = re.compile(r"Module : ([^\n]*)\n=+\nSCORE\s+LINE\s+COND\s+TOGGLE FSM\s+BRANCH\s*\n"
                 r"\s*([\d.]+)\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)\s+([\d.-]+)\s+([\d.]+)")


def scan(base, label):
    print(f"==== {label} ====")
    if not os.path.isdir(base):
        print("  (missing)")
        return
    for d in sorted(os.listdir(base)):
        if "tb_unit" not in d or d.endswith(".tgz"):
            continue
        mf = os.path.join(base, d, "modinfo.txt")
        if not os.path.exists(mf):
            continue
        txt = open(mf, encoding="utf-8", errors="replace").read()
        name = d.replace("urg_", "").replace("20261208_cov_r2_", "")
        for m in HDR.finditer(txt):
            mod = m.group(1).strip()
            if mod in MODS:
                print(f"  {name} :: {mod}: LINE={m.group(2)} COND={m.group(3)} "
                      f"BRANCH={m.group(6)}")


scan(os.path.join(LROOT, "sim", "logs", "20261208_full_regression_dryrun",
                  "20261208_full_regression_dryrun"), "BEFORE (dryrun)")
scan(os.path.join(LROOT, "sim", "logs", "20261208_cov_r2"), "AFTER (cov_r2)")
