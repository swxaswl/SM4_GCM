# -*- coding: utf-8 -*-
"""renumber_def6_entry.py — 小刘条目改号 D-2026-12-10-7 → D-2026-12-10-8（避与小孙并发条目重号）"""
import os

LROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
P = os.path.join(LROOT, "doc", "decision_log.md")
raw = open(P, "rb").read()
txt = raw.decode("utf-8")

OLD = "### D-2026-12-10-7 DEF-6 定案（C1-a∗C1-b 复合）+ 双修落地、双门绿"
NEW = "### D-2026-12-10-8 DEF-6 定案（C1-a∗C1-b 复合）+ 双修落地、双门绿"
assert txt.count(OLD) == 1, f"count={txt.count(OLD)}"
txt = txt.replace(OLD, NEW, 1)

eol = "\r\n" if b"\r\n" in raw else "\n"
open(P, "wb").write(txt.replace("\r\n", "\n").replace("\n", eol).encode("utf-8"))
print("renumbered to D-2026-12-10-8")
