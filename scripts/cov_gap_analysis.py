# -*- coding: utf-8 -*-
"""D-2026-12-08-7 覆盖率缺口逐 bin 提取。
解析 8 份 urg modinfo.txt：逐模块 line/branch/cond 分数 + 未覆盖 bin 清单。
输出: stdout + sim/logs/20261208_cov_boost/cov_gap_bins.md
"""
import io
import os
import re
import sys

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")

LROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
BASE = os.path.join(LROOT, "sim", "logs", "20261208_full_regression_dryrun",
                   "20261208_full_regression_dryrun")

REPORTS = [
    "urg_tb_unit_gcm_ctr__s1",
    "urg_tb_unit_sm4_key_exp__s1",
    "urg_tb_unit_sm4_enc_core__s1",
    "urg_tb_unit_ghash_core__s1",
    "urg_tb_unit_ghash_tag__s1",
    "urg_tb_unit_gcm_regs__s1",
    "urg_tb_unit_gcm_ctl__s1",
    "urg_tb_unit_gcm_ctl__s2",
]

SCORE_RE = re.compile(
    r"Module : ([^\n]*)\n=+\nSCORE\s+LINE\s+COND\s+TOGGLE FSM\s+BRANCH\s*\n"
    r"\s*([\d.\-]+)\s+([\d.\-]+)\s+([\d.\-]+)\s+([\d.\-]+)\s+([\d.\-]+)\s+([\d.\-]+)")


def split_modules(t):
    """按 'Module : X' 头切分，返回 [(name, body)]"""
    out = []
    idxs = [(m.start(), m.group(1).strip())
            for m in re.finditer(r"Module : ([^\n]*)\n=+\n", t)]
    for i, (pos, name) in enumerate(idxs):
        end = idxs[i + 1][0] if i + 1 < len(idxs) else len(t)
        out.append((name, t[pos:end]))
    return out


def branch_bins(body):
    """返回 (总数, 已覆盖, [未覆盖 IF 行号]) 与逐 bin 明细"""
    m = re.search(r"Branch Coverage for Module : .*?\n\s*Line No\. Total Covered Percent\s*\n"
                  r"Branches\s+(\d+)\s+(\d+)", body)
    if not m:
        return None
    tot, cov = int(m.group(1)), int(m.group(2))
    table = re.findall(r"(IF|CASE|COND|UNCOND)\s+(\d+)\s+(\d+)\s+(\d+)\s+[\d.]+", body)
    unc_lines = [int(ln) for kind, ln, tt, cc in table if int(cc) < int(tt)]
    return tot, cov, unc_lines, table


def cond_bins(body):
    m = re.search(r"Cond Coverage for Module : .*?\n.*?Conditions\s+(\d+)\s+(\d+)", body, re.S)
    if not m:
        return None
    tot, cov = int(m.group(1)), int(m.group(2))
    # 逐条 EXPRESSION/SUB-EXPRESSION 块：含 'Not Covered' 行号
    unc = []
    for bm in re.finditer(r" LINE\s+(\d+)\n (?:SUB-)?EXPRESSION ([^\n]*)\n(.*?)(?=\n LINE|\n-{10,}|\Z)",
                          body, re.S):
        ln, expr, blk = bm.group(1), bm.group(2).strip(), bm.group(3)
        if "Not Covered" in blk:
            # 找未覆盖的组合
            rows = re.findall(r"^([01 ]{3,}?)\s+(Covered|Not Covered)\s*$", blk, re.M)
            bad = [r[0].strip() for r in rows if r[1] == "Not Covered"]
            unc.append((int(ln), expr, bad))
    return tot, cov, unc


def line_unc(body):
    m = re.search(r"Line Coverage for Module : .*?\n.*?TOTAL\s+(\d+)\s+(\d+)", body, re.S)
    if not m:
        return None
    return int(m.group(1)), int(m.group(2))


def main():
    alllines = []
    for r in REPORTS:
        p = os.path.join(BASE, r, "modinfo.txt")
        if not os.path.exists(p):
            alllines.append(f"[MISS] {r}")
            continue
        t = open(p, encoding="utf-8", errors="replace").read()
        alllines.append(f"\n########## {r} ##########")
        for name, body in split_modules(t):
            if not name:
                continue
            sc = SCORE_RE.search(body)
            sctxt = (f"line={sc.group(3)} cond={sc.group(4)} br={sc.group(7)}"
                     if sc else "no-score")
            alllines.append(f"\n=== MODULE [{name}] {sctxt}")
            lu = line_unc(body)
            if lu:
                alllines.append(f"  LINE: {lu[1]}/{lu[0]} unc={lu[0]-lu[1]}")
            bb = branch_bins(body)
            if bb:
                tot, cov, unc_lines, table = bb
                alllines.append(f"  BRANCH: {cov}/{tot} unc_bins={tot-cov} unc_at_lines={unc_lines}")
            cb = cond_bins(body)
            if cb:
                tot, cov, unc = cb
                alllines.append(f"  COND: {cov}/{tot} unc_exprs={len(unc)}")
                for ln, expr, bad in unc:
                    alllines.append(f"    L{ln} {expr[:80]}  UNC-combo={bad}")
    txt = "\n".join(alllines)
    print(txt)
    outdir = os.path.join(LROOT, "sim", "logs", "20261208_cov_boost")
    os.makedirs(outdir, exist_ok=True)
    with open(os.path.join(outdir, "cov_gap_bins.md"), "w", encoding="utf-8") as f:
        f.write("# D-2026-12-08-7 未覆盖 bin 逐项提取（源=8 份 urg modinfo.txt）\n")
        f.write("```\n" + txt + "\n```\n")


if __name__ == "__main__":
    main()
