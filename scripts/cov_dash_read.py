# -*- coding: utf-8 -*-
"""DLP 透明读取：提取 8 份 urg dashboard 数值（before=dryrun，after=cov_r2）。"""
import io
import os
import re
import sys

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")
LROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
PAT = re.compile(r"SCORE\s+LINE\s+COND\s+TOGGLE FSM\s+BRANCH\s*\n([\d.\s]+)")


def show(base, tag):
    print(f"==== {tag} ====")
    if not os.path.isdir(base):
        print("  (missing)", base)
        return
    for d in sorted(os.listdir(base)):
        if "tb_unit" not in d:
            continue
        db = os.path.join(base, d, "dashboard.txt")
        if not os.path.exists(db):
            print(f"  {d}: NO-DASH")
            continue
        txt = open(db, encoding="utf-8", errors="replace").read()
        m = PAT.search(txt)
        name = d.replace("urg_", "").replace("20261208_cov_r2_", "")
        if m:
            vals = m.group(1).split()
            # SCORE LINE COND TOGGLE FSM BRANCH
            print(f"  {name}: SCORE={vals[0]} LINE={vals[1]} COND={vals[2]} "
                  f"TOGGLE={vals[3]} FSM={vals[4]} BRANCH={vals[5]}")
        else:
            print(f"  {name}: NO-MATCH")


show(os.path.join(LROOT, "sim", "logs", "20261208_full_regression_dryrun",
                  "20261208_full_regression_dryrun"), "BEFORE (dryrun)")
show(os.path.join(LROOT, "sim", "logs", "20261208_cov_boost",
                  "20261208_cov_boost_urg"), "BEFORE+R1 (cov_boost gcm_ctr)")
show(os.path.join(LROOT, "sim", "logs", "20261208_cov_r2"), "AFTER (cov_r2)")
