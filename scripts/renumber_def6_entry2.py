# -*- coding: utf-8 -*-
"""renumber_def6_entry2.py — 小刘条目改号 D-2026-12-10-9 + DEF-6 单小节改 §10（避并发重号）"""
import os

LROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))

# ---- 1) decision_log：条目号 + §引用 ----
P1 = os.path.join(LROOT, "doc", "decision_log.md")
raw = open(P1, "rb").read()
txt = raw.decode("utf-8")
reps1 = [
    ("### D-2026-12-10-8 DEF-6 定案（C1-a∗C1-b 复合）+ 双修落地、双门绿",
     "### D-2026-12-10-9 DEF-6 定案（C1-a∗C1-b 复合）+ 双修落地、双门绿"),
    ("自证推演（p8 TLAST 逐拍表）落 DEF-6 §8.3",
     "自证推演（p8 TLAST 逐拍表）落 DEF-6 §10.3"),
]
for o, n in reps1:
    assert txt.count(o) == 1, (o, txt.count(o))
    txt = txt.replace(o, n, 1)
eol = "\r\n" if b"\r\n" in raw else "\n"
open(P1, "wb").write(txt.replace("\r\n", "\n").replace("\n", eol).encode("utf-8"))
print("decision_log renumbered to D-2026-12-10-9")

# ---- 2) DEF-6 缺陷单：小刘小节 8.x → 10.x ----
P2 = os.path.join(LROOT, "doc", "defect_DEF-2026-12-09-6_tail_packet_stranding.md")
raw = open(P2, "rb").read()
txt = raw.decode("utf-8")
reps2 = [
    ("## 8. 定案与修复（2026-12-10，小刘，D-2026-12-10-6 事 1/2）",
     "## 10. 定案与修复（2026-12-10，小刘，D-2026-12-10-6 事 1/2）"),
    ("### 8.1 判别探针（1 点判别，自有探针流程，TB 零改动）",
     "### 10.1 判别探针（1 点判别，自有探针流程，TB 零改动）"),
    ("### 8.2 修复（仅 gcm_ctl.sv，最小 diff）",
     "### 10.2 修复（仅 gcm_ctl.sv，最小 diff）"),
    ("### 8.3 自证推演（p8 TLAST 拍逐拍表；修后不跑仿真，统一复测小孙执行）",
     "### 10.3 自证推演（p8 TLAST 拍逐拍表；修后不跑仿真，统一复测小孙执行）"),
    ("### 8.4 双门",
     "### 10.4 双门"),
]
for o, n in reps2:
    assert txt.count(o) == 1, (o, txt.count(o))
    txt = txt.replace(o, n, 1)
open(P2, "wb").write(txt.replace("\r\n", "\n").replace("\n", eol).encode("utf-8"))
print("def6 sections renumbered to 10.x")
