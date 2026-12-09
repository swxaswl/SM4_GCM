# -*- coding: utf-8 -*-
"""AFTER 未覆盖 bin 快查（ghash_core / gcm_regs / gcm_ctr DUT）。"""
import io
import os
import re
import sys

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")
LROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
BASE = os.path.join(LROOT, "sim", "logs", "20261208_cov_r2")
WANT = {"tb_unit_ghash_core": r"\LIB_RTL.ghash_core",
        "tb_unit_ghash_tag": r"\LIB_RTL.ghash_core",
        "tb_unit_gcm_regs": r"\LIB_RTL.gcm_regs",
        "tb_unit_gcm_ctr": r"\LIB_RTL.gcm_ctr",
        "tb_unit_sm4_key_exp": r"\LIB_RTL.sm4_key_exp"}
SEG = re.compile(r"Module : (\S+) *\n=+\n(.*?)(?=\nModule : |\Z)", re.S)

for d in sorted(os.listdir(BASE)):
    if d.endswith(".tgz") or "tb_unit" not in d:
        continue
    name = d.replace("20261208_cov_r2_", "")
    if name not in WANT:
        continue
    mf = os.path.join(BASE, d, "modinfo.txt")
    if not os.path.exists(mf):
        continue
    txt = open(mf, encoding="utf-8", errors="replace").read()
    for m in SEG.finditer(txt):
        if m.group(1).strip() != WANT[name]:
            continue
        body = m.group(2)
        print(f"==== {name} :: {WANT[name]} ====")
        for line in body.splitlines():
            s = line.strip()
            if s.startswith("LINE:") or s.startswith("BRANCH:") or s.startswith("COND:") \
               or s.startswith("L") and "UNC-combo" in s:
                print("  " + s)
