# -*- coding: utf-8 -*-
"""remote_full_regression.py —— 全量回归一键脚本（M6 DEF-4 收口后设计门收口的验证门动作）

用法：
  python scripts/remote_full_regression.py full                    # 正式全量回归（8 用例集+lint 全模块+cov 合并+归档）
  python scripts/remote_full_regression.py upload reg lint cov merge archive   # 分阶段
  python scripts/remote_full_regression.py --dryrun --items 1,8 --lint gcm_ctl full   # 干跑（DRYRUN，仅验链路）

8 用例集口径（正式回归判据不动，源=doc/verification_matrix.md）：
  #1~#7 = tb_unit_gcm_ctr / sm4_key_exp / sm4_enc_core / ghash_core / ghash_tag / gcm_regs / gcm_ctl
  #8    = bubbleless（TC-M6-11~13 零气泡用例已并入 tb_unit_gcm_ctl，以 SEED=2 复跑该 TB 专判
          BUBBLELESS_RESULT；覆盖率单列 1 对双 vdb，合「urg 双 vdb 8 份」= 8 对 16 目录一次 urg 合并）
判据：
  * TB 条目：make run judge 通过（TB_RESULT=PASS 且 [TESTCASE] FAIL=0）〔R4.4/TC-LANG-2〕
  * bubbleless 条目：BUBBLELESS_RESULT=PASS〔DEF-2026-12-08-4 收口〕
  * lint：verilator 全模块 WARN=0 / UNDRIVEN=0 / UNUSED=0〔R2.0/R4.4/TC-LINT-1〕
  * 覆盖率：urg 双 vdb 8 份合并 = 每条目 1 份 urg（设计 vdb+测试 vdb 合并，共 8 份〔Makefile coverage 口径〕）；
  merge 阶段逐份解析行/分支/条件并汇总（取 8 份最小值对照 ③-10 门禁：行/分支/条件每项 ≥90%
  〔③-10 裁决/R5.4〕，未达标书面风险放行）。注意：VCS urg 只能合并同一 TB 顶
  （同一设计）的 vdb，跨 TB 单报告合并会报 CMR-VCINF 并丢弃实例级数据（DRYRUN 2026-12-08 实测），故不产出
  跨 TB 伪合并报告。
归档：sim/logs/{YYYYMMDD}_full_regression/（远端 + 回传本地；--dryrun 时目录加 _dryrun 后缀、报告打 DRYRUN 标记，
      不作为正式回归证据）。不覆盖任何旧归档（D-2）。
红线：不改 RTL/TB；不改 sim/Makefile 判定逻辑；不降低验收标准。凭据：doc/server_access.md（paramiko 密码通道）。
"""
import argparse
import datetime
import hashlib
import os
import re
import shlex
import sys
import tarfile

import paramiko

HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
RROOT = "/home/songwenlong/work/SM4_GCM"
LROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
VCS_HOME = "/opt/synopsys2023/vcs/vcs/V-2023.12-SP1"
URG = f"{VCS_HOME}/linux64/bin/urg1"

# ---------------- 8 用例集（一次全跑） ----------------
ITEMS = [
    {"id": 1, "name": "tb_unit_gcm_ctr",      "tb": "tb_unit_gcm_ctr",      "seed": 1, "mark": "TB_RESULT"},
    {"id": 2, "name": "tb_unit_sm4_key_exp",  "tb": "tb_unit_sm4_key_exp",  "seed": 1, "mark": "TB_RESULT"},
    {"id": 3, "name": "tb_unit_sm4_enc_core", "tb": "tb_unit_sm4_enc_core", "seed": 1, "mark": "TB_RESULT"},
    {"id": 4, "name": "tb_unit_ghash_core",   "tb": "tb_unit_ghash_core",   "seed": 1, "mark": "TB_RESULT"},
    {"id": 5, "name": "tb_unit_ghash_tag",    "tb": "tb_unit_ghash_tag",    "seed": 1, "mark": "TB_RESULT"},
    {"id": 6, "name": "tb_unit_gcm_regs",     "tb": "tb_unit_gcm_regs",     "seed": 1, "mark": "TB_RESULT"},
    {"id": 7, "name": "tb_unit_gcm_ctl",      "tb": "tb_unit_gcm_ctl",      "seed": 1, "mark": "TB_RESULT"},
    {"id": 8, "name": "bubbleless",           "tb": "tb_unit_gcm_ctl",      "seed": 2, "mark": "BUBBLELESS_RESULT"},
]

PKG = ["rtl/sm4_gcm_pkg.sv"]
RTL_ALL = PKG + [
    "rtl/gcm_ctr/gcm_ctr.sv",
    "rtl/sm4_key_exp/sm4_key_exp.sv",
    "rtl/sm4_enc_core/sm4_enc_core.sv",
    "rtl/ghash_core/ghash_core.sv",
    "rtl/gcm_ctl/gcm_ctl.sv",
    "rtl/gcm_regs/gcm_regs.sv",
    "rtl/gcm_axis_if/gcm_axis_if.sv",
    "rtl/gcm_cfg_cdc/gcm_cfg_cdc.sv",
    "rtl/gcm_err_obs/gcm_err_obs.sv",
    "rtl/sm4_gcm_top/sm4_gcm_top.sv",
]

# lint 全模块（每模块独立 verilator --lint-only；top 依赖仅 sm4_gcm_top）
LINT_MODULES = [
    ("gcm_ctr",       PKG + ["rtl/gcm_ctr/gcm_ctr.sv"]),
    ("sm4_key_exp",   PKG + ["rtl/sm4_key_exp/sm4_key_exp.sv"]),
    ("sm4_enc_core",  PKG + ["rtl/sm4_enc_core/sm4_enc_core.sv"]),
    ("ghash_core",    PKG + ["rtl/ghash_core/ghash_core.sv"]),
    ("gcm_ctl",       PKG + ["rtl/gcm_ctl/gcm_ctl.sv"]),
    ("gcm_regs",      PKG + ["rtl/gcm_regs/gcm_regs.sv"]),
    ("gcm_axis_if",   PKG + ["rtl/gcm_axis_if/gcm_axis_if.sv"]),
    ("gcm_cfg_cdc",   PKG + ["rtl/gcm_cfg_cdc/gcm_cfg_cdc.sv"]),
    ("gcm_err_obs",   PKG + ["rtl/gcm_err_obs/gcm_err_obs.sv"]),
    ("sm4_gcm_top",   RTL_ALL),
]

TB_FILES = [
    "tb/common/tb_utils_pkg.sv", "tb/common/golden_file_pkg.sv", "tb/common/ghash_stream_pkg.sv",
    "tb/unit/tb_unit_gcm_ctr.sv", "tb/unit/tb_unit_sm4_key_exp.sv", "tb/unit/tb_unit_sm4_enc_core.sv",
    "tb/unit/tb_unit_ghash_core.sv", "tb/unit/tb_unit_ghash_tag.sv", "tb/unit/tb_unit_gcm_regs.sv",
    "tb/unit/tb_unit_gcm_ctl.sv",
]
SIM_FILES = [
    "sim/Makefile", "sim/filelist", "sim/regression.list", "sim/synopsys_sim.setup", "sim/dump_fsdb_vcs.tcl",
]
GOLDEN_FILES = [
    "tools/golden/vectors/sm4_block_kat_v0.txt", "tools/golden/vectors/gcm_vectors_v0.txt",
    "tools/golden/gmssl.version.lock",
]

# ---------------- 全局状态 ----------------
TAG = ""
LOGDIR = ""
RESULTS = {}    # item_id -> {"ok": bool, "note": str}
LINT_RES = {}   # mod -> {"warn": n, "undriven": n, "unused": n, "ok": bool}
COV_RES = {}    # metric -> pct(float or None)；= 8 份最小值
COV_ITEMS = {}  # item_id -> {"line":..,"branch":..,"cond":..}（逐份 urg）


def log(msg):
    print(msg, flush=True)
    try:
        with open(os.path.join(LOGDIR, "console_all.log"), "a", encoding="utf-8") as f:
            f.write(msg + "\n")
    except Exception:
        pass


def run_cmd(ssh, cmd, timeout=7200, tee=None):
    # shlex.quote 整体引用：命令内部的引号/括号/$() 按远端 bash -lc 语义执行（DRYRUN 实测裸拼会破引号）
    script = f"source /opt/tools/synopsys/env.sh 2>/dev/null; {cmd}"
    full = "bash -lc " + shlex.quote(script)
    log(f"[CMD] {cmd}")
    stdin, stdout, stderr = ssh.exec_command(full, timeout=timeout)
    out = stdout.read().decode("utf-8", "replace")
    err = stderr.read().decode("utf-8", "replace")
    rc = stdout.channel.recv_exit_status()
    log(out)
    if err.strip():
        log(f"[STDERR]\n{err}")
    log(f"[EXIT] rc={rc}")
    if tee:
        with open(os.path.join(LOGDIR, tee), "a", encoding="utf-8") as f:
            f.write(out + "\n" + err + "\n")
    return rc, out + "\n" + err


def fetch_text(ssh, rpath):
    sftp = ssh.open_sftp()
    try:
        with sftp.open(rpath) as f:
            return f.read().decode("utf-8", "replace")
    except Exception as e:
        log(f"[FETCH-FAIL] {rpath}: {e}")
        return ""
    finally:
        sftp.close()


def judge_item(it, logtext, rc):
    if rc != 0:
        return False, "make run rc!=0"
    if it["mark"] == "BUBBLELESS_RESULT":
        ok = re.search(r"^BUBBLELESS_RESULT: PASS", logtext, re.M) is not None
        return ok, "BUBBLELESS_RESULT=" + ("PASS" if ok else "FAIL/缺失")
    if re.search(r"\[TESTCASE\].*FAIL", logtext):
        return False, "[TESTCASE] 存在 FAIL"
    ok = "TB_RESULT: PASS" in logtext
    return ok, "TB_RESULT=" + ("PASS" if ok else "FAIL/缺失")


def vdb_tag(it):
    return f"{it['tb']}__s{it['seed']}"


def selected_items(sel):
    if not sel:
        return ITEMS
    ids = [int(x) for x in sel.split(",") if x.strip()]
    return [it for it in ITEMS if it["id"] in ids]


def lint_targets(sel):
    if not sel or sel == "all":
        return LINT_MODULES
    names = [x.strip() for x in sel.split(",") if x.strip()]
    return [m for m in LINT_MODULES if m[0] in names]


# ---------------- 各阶段 ----------------
def phase_upload(ssh):
    sftp = ssh.open_sftp()
    files = RTL_ALL + TB_FILES + SIM_FILES + GOLDEN_FILES
    for rel in files:
        lp = os.path.join(LROOT, rel.replace("/", os.sep))
        rp = f"{RROOT}/{rel}"
        run_cmd(ssh, f"mkdir -p {os.path.dirname(rp)}", timeout=120)
        sftp.put(lp, rp)
        log(f"[UPLOAD] {rel} ok")
    sftp.close()
    run_cmd(ssh, f"mkdir -p {RROOT}/sim/logs/{TAG}", timeout=120)


def phase_reg(ssh, items):
    for it in items:
        rc, out = run_cmd(ssh, f"cd {RROOT}/sim && make run TB={it['tb']} SEED={it['seed']} 2>&1",
                          timeout=7200, tee=f"console_reg_{it['name']}.log")
        logtext = fetch_text(ssh, f"{RROOT}/sim/vcs_work/log/simv_{it['tb']}.log")
        run_cmd(ssh, f"cp -f {RROOT}/sim/vcs_work/log/simv_{it['tb']}.log "
                     f"{RROOT}/sim/logs/{TAG}/simv_{it['name']}.log", timeout=120)
        ok, note = judge_item(it, logtext, rc)
        RESULTS[it["id"]] = {"ok": ok, "note": note}
        log(f"[ITEM {it['id']}] {it['name']} (TB={it['tb']} SEED={it['seed']}): "
            f"{'PASS' if ok else 'FAIL'} ({note})")


def phase_lint(ssh, mods):
    run_cmd(ssh, f"cd {RROOT}/sim && mkdir -p lint_full", timeout=120)
    for mod, files in mods:
        fstr = " ".join(f"{RROOT}/{f}" for f in files)
        cmd = (f"cd {RROOT}/sim && verilator --lint-only -Wall -Wno-DECLFILENAME -Wno-VARHIDDEN "
               f"--top-module {mod} {fstr} > lint_full/lint_{mod}.log 2>&1; "
               f"echo LINT_EXIT=$?; "
               f"echo WARN=$(grep -c '%Warning' lint_full/lint_{mod}.log); "
               f"echo UNDRIVEN=$(grep -c UNDRIVEN lint_full/lint_{mod}.log); "
               f"echo UNUSED=$(grep -c UNUSED lint_full/lint_{mod}.log)")
        rc, out = run_cmd(ssh, cmd, timeout=900, tee=f"console_lint_{mod}.log")
        g = lambda k: (re.search(rf"{k}=(\d+)", out) or [None, "-1"])[1]
        warn, und, unu = int(g("WARN")), int(g("UNDRIVEN")), int(g("UNUSED"))
        ok = (rc == 0 and warn == 0 and und == 0 and unu == 0)
        LINT_RES[mod] = {"warn": warn, "undriven": und, "unused": unu, "ok": ok}
        log(f"[LINT] {mod}: WARN={warn} UNDRIVEN={und} UNUSED={unu} -> {'PASS' if ok else 'FAIL'}")


def phase_cov(ssh, items):
    cov_env = (f"export VCS_HOME={VCS_HOME}; "
               f"export LD_LIBRARY_PATH=$VCS_HOME/linux64/lib:$LD_LIBRARY_PATH; ")
    for it in items:
        tag = vdb_tag(it)
        rc, out = run_cmd(ssh, f"cd {RROOT}/sim && {cov_env} make coverage TB={it['tb']} "
                               f"SEED={it['seed']} URG={URG} 2>&1",
                          timeout=7200, tee=f"console_cov_{it['name']}.log")
        # 双 vdb 按条目改名隔离（同 TB 多 seed 不互相并入，保证「双 vdb 8 份」各自独立）
        run_cmd(ssh, f"cd {RROOT}/sim && rm -rf vcs_work/simv_{tag}.vdb vcs_work/cov_{tag}.vdb "
                     f"vcs_work/log/urg_{tag} && "
                     f"mv vcs_work/simv_{it['tb']}.vdb vcs_work/simv_{tag}.vdb && "
                     f"mv vcs_work/cov_{it['tb']}.vdb vcs_work/cov_{tag}.vdb && "
                     f"mv vcs_work/log/urg_{it['tb']} vcs_work/log/urg_{tag}", timeout=300)
        RESULTS.setdefault(it["id"], {})["cov_rc"] = rc
        log(f"[COV] item {it['id']} {it['name']}: rc={rc}, 双 vdb 归位 simv_{tag}.vdb + cov_{tag}.vdb")


def phase_merge(ssh, items):
    """覆盖率合并 = 「urg 双 vdb 8 份」：每条目 1 份 urg（设计 vdb+测试 vdb 成对合并），
    逐份解析行/分支/条件后汇总对照 ③-10。不产出跨 TB 单报告伪合并（VCS 层次不兼容，见文件头）。"""
    cov_env = (f"export VCS_HOME={VCS_HOME}; "
               f"export LD_LIBRARY_PATH=$VCS_HOME/linux64/lib:$LD_LIBRARY_PATH; ")
    for it in items:
        tag = vdb_tag(it)
        html = fetch_text(ssh, f"{RROOT}/sim/vcs_work/log/urg_{tag}/dashboard.html")
        if "Total Coverage Summary" not in html:
            # make coverage 未留报告则按双 vdb 补跑该份 urg
            run_cmd(ssh, f"cd {RROOT}/sim && {cov_env} {URG} -dir vcs_work/simv_{tag}.vdb "
                         f"vcs_work/cov_{tag}.vdb -report vcs_work/log/urg_{tag} -format both 2>&1",
                    timeout=1800, tee=f"console_cov_merge_{it['name']}.log")
            html = fetch_text(ssh, f"{RROOT}/sim/vcs_work/log/urg_{tag}/dashboard.html")
        vals = parse_dashboard(html)
        COV_ITEMS[it["id"]] = vals
        log(f"[COV-ITEM {it['id']}] {it['name']} (双 vdb 份 {len(COV_ITEMS)}/{len(items)}): "
            f"line={vals.get('line')} branch={vals.get('branch')} cond={vals.get('cond')}")
    for key in ("line", "branch", "cond"):
        got = [v[key] for v in COV_ITEMS.values() if v.get(key) is not None]
        if got:
            COV_RES[key] = min(got)
    log(f"[COV-MERGE] 8 份最小值: line={COV_RES.get('line')} branch={COV_RES.get('branch')} "
        f"cond={COV_RES.get('cond')}（逐份 urg_*__*/dashboard.html，③-10 对照取最小值）")


def parse_dashboard(html):
    """urg dashboard.html 'Total Coverage Summary' 行顺序：SCORE LINE COND TOGGLE FSM BRANCH"""
    m = re.search(r"Total Coverage Summary.*?</tr><tr>(.*?)</tr>", html, re.S)
    if not m:
        return {}
    vals = re.findall(r">\s*(\d+\.\d+)</td>", m.group(1))
    if len(vals) >= 6:
        return {"score": float(vals[0]), "line": float(vals[1]), "cond": float(vals[2]),
                "toggle": float(vals[3]), "fsm": float(vals[4]), "branch": float(vals[5])}
    return {}


def phase_archive(ssh, items):
    sftp = ssh.open_sftp()
    # 远端基线清单（md5 存证：跑的是哪版 RTL/TB）
    rc, out = run_cmd(ssh, f"cd {RROOT} && md5sum {' '.join(RTL_ALL + TB_FILES)} "
                           f"> sim/logs/{TAG}/manifest_md5.txt; "
                           f"cp -f sim/vcs_work/log/lint_*.log sim/logs/{TAG}/ 2>/dev/null; "
                           f"cp -rf sim/lint_full sim/logs/{TAG}/lint_full 2>/dev/null; "
                           f"for d in sim/vcs_work/log/urg_*; do [ -d \"$d\" ] && "
                           f"cp -rf \"$d\" sim/logs/{TAG}/$(basename \"$d\"); done; "
                           f"cp -f sim/vcs_work/log/vcs_*.log sim/vcs_work/log/vlogan_*.log sim/logs/{TAG}/ 2>/dev/null; "
                           f"cd sim/logs && tar czf {TAG}.tgz {TAG} && ls -la {TAG}.tgz",
                      timeout=900, tee="console_archive.log")
    ldir = os.path.join(LROOT, "sim", "logs", TAG)
    os.makedirs(ldir, exist_ok=True)
    try:
        sftp.get(f"{RROOT}/sim/logs/{TAG}.tgz", os.path.join(ldir, f"{TAG}.tgz"))
        with tarfile.open(os.path.join(ldir, f"{TAG}.tgz")) as t:
            try:
                t.extractall(ldir, filter="data")
            except TypeError:
                t.extractall(ldir)
        log(f"[ARCHIVE] 远端+本地归档完成: sim/logs/{TAG}/（tgz 回传并解包）")
    except Exception as e:
        log(f"[ARCHIVE-FAIL] {e}")
    sftp.close()


# ---------------- 汇总报告（按 doc/full_regression_summary_template.md 回填） ----------------
def write_summary(items):
    tpl_path = os.path.join(LROOT, "doc", "full_regression_summary_template.md")
    with open(tpl_path, encoding="utf-8") as f:
        txt = f.read()
    rep = {
        "{{TAG}}": TAG + ("（DRYRUN）" if TAG.endswith("_dryrun") else ""),
        "{{DATE}}": datetime.date.today().isoformat(),
        "{{W1}}": "□", "{{W2}}": "□", "{{W3}}": "□", "{{W4}}": "□",
        "{{J_W}}": "人工核对", "{{UNCOV}}": "待填", "{{J_UNCOV}}": "人工核对",
    }
    for it in ITEMS:
        r = RESULTS.get(it["id"])
        rep[f"{{{{R{it['id']}}}}}"] = ("PASS" if r and r.get("ok") else "FAIL" if r else "未跑")
    if LINT_RES:
        all_ok = all(v["ok"] for v in LINT_RES.values())
        rep["{{LINT}}"] = " / ".join(f"{k}:W{v['warn']}/U{v['undriven']}/N{v['unused']}"
                                     for k, v in LINT_RES.items())
        rep["{{J_LINT}}"] = "PASS" if all_ok else "FAIL"
    else:
        rep["{{LINT}}"], rep["{{J_LINT}}"] = "未跑", "未跑"
    for key, tok in (("line", "{{C_LINE}}"), ("branch", "{{C_BRANCH}}"), ("cond", "{{C_COND}}")):
        v = COV_RES.get(key)
        rep[tok] = f"{v}%（8 份 min）" if v is not None else "未取得"
        jtok = tok.replace("{{C_", "{{J_")
        rep[jtok] = ("PASS" if v is not None and v >= 90.0 else
                     "风险放行" if v is not None else "未判定")
    cov_ok = all(COV_RES.get(k) is not None and COV_RES[k] >= 90.0 for k in ("line", "branch", "cond"))
    items_ok = len(items) == len(ITEMS) and all(RESULTS.get(i["id"], {}).get("ok") for i in ITEMS)
    lint_ok = bool(LINT_RES) and all(v["ok"] for v in LINT_RES.values())
    if TAG.endswith("_dryrun"):
        ran = sum(1 for i in items if i["id"] in RESULTS)
        verdict = (f"【DRYRUN】链路验证（{ran}/{len(ITEMS)} 条目已跑），不作签核证据；"
                   f"正式回归须 8/8 全跑后按本表判据签核")
    else:
        verdict = "PASS-可签核" if (items_ok and lint_ok and cov_ok) else "FAIL-阻断（转缺陷单或书面风险放行）"
    rep["{{VERDICT}}"] = verdict
    for k, v in rep.items():
        txt = txt.replace(k, str(v))
    out_path = os.path.join(LOGDIR, "full_regression_summary.md")
    with open(out_path, "w", encoding="utf-8") as f:
        f.write(txt)
    log(f"[SUMMARY] {out_path}")
    log("\n".join(f"  item {i['id']} {i['name']}: "
                  f"{'PASS' if RESULTS.get(i['id'], {}).get('ok') else 'FAIL/未跑'}"
                  for i in ITEMS))


def main():
    global TAG, LOGDIR
    ap = argparse.ArgumentParser()
    ap.add_argument("phases", nargs="*", default=["full"],
                    choices=["upload", "reg", "lint", "cov", "merge", "archive", "full"])
    ap.add_argument("--dryrun", action="store_true", help="干跑：目录加 _dryrun 后缀、报告标 DRYRUN，不作正式证据")
    ap.add_argument("--items", default="", help="只跑指定条目，如 1,8（缺省 8 条全跑；正式回归必须全跑）")
    ap.add_argument("--lint", default="all", help="lint 模块名逗号分隔（缺省 all=全模块）")
    ap.add_argument("--date", default="", help="覆盖日期串 YYYYMMDD（缺省取当天）")
    args = ap.parse_args()
    phases = args.phases if args.phases != ["full"] else ["upload", "reg", "lint", "cov", "merge", "archive"]
    date = args.date or datetime.date.today().strftime("%Y%m%d")
    TAG = f"{date}_full_regression" + ("_dryrun" if args.dryrun else "")
    LOGDIR = os.path.join(LROOT, "sim", "logs", TAG)
    os.makedirs(LOGDIR, exist_ok=True)
    log(f"==== 全量回归 {'【DRYRUN 链路验证，不作正式证据】' if args.dryrun else '【正式】'} "
        f"TAG={TAG} phases={phases} ====")
    items = selected_items(args.items)
    mods = lint_targets(args.lint)
    log(f"[SCOPE] items={[i['name'] for i in items]} lint={[m[0] for m in mods]}")

    ssh = paramiko.SSHClient()
    ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    ssh.connect(HOST, username=USER, password=PW, timeout=20)
    try:
        if "upload" in phases:
            phase_upload(ssh)
        if "reg" in phases:
            phase_reg(ssh, items)
        if "lint" in phases:
            phase_lint(ssh, mods)
        if "cov" in phases:
            phase_cov(ssh, items)
        if "merge" in phases:
            phase_merge(ssh, items)
        if any(p in phases for p in ("reg", "lint", "cov", "merge", "archive")):
            write_summary(items)
        if "archive" in phases:
            phase_archive(ssh, items)
    finally:
        ssh.close()
    log("==== DONE ====")


if __name__ == "__main__":
    main()
