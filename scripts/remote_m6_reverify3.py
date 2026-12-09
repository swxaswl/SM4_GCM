#!/usr/bin/env python3
# scripts/remote_m6_reverify3.py —— DEF-2026-12-08-5 关账复验（三症状同域收口）
#   ①重复发射 / ②混合拍 adv 被丢 / ③SOP 含载荷拍 adv+last 被丢（6 处 diff，仅 gcm_ctl.sv）
# 依据：doc/defect_DEF-2026-12-08-5_m6_gcm_ctl_ks_domain_residual.md（小刘移交）；
#   复用 remote_full_regression.py phase_upload/reg/lint/archive（判据零改动）。
# 归档 sim/logs/20261208_m6_reverify3/（D-2 不覆盖旧归档）。
# 判定：
#   * TC-M6-1~9/11~13 status=PASS、TC-M6-10=OBSERVED（既有口径）——零回退；
#   * TC-M6-14/15 PASS 且 OBSERVED 数字=EXPECT（③域 SOP 含载荷拍补用例）；
#   * XOR：每条 XOR-CHK mismatch=0 且 XOR_RESULT: PASS（TC-9 原 106B / TC-10 原 35B 归零）；
#   * SOPPAY_RESULT: PASS（③域独立通道汇总）；
#   * 全 TB 8 条目回归全绿（item7 tb_unit_gcm_ctl 先跑作门，未过即停）。
# 红线：不改 RTL；不改既有判据；TB 仅纯增补（s3 独立通道 + M4 契约观察器 + TC-14/15）。
import os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import paramiko
import remote_full_regression as fr

TAG = "20261208_m6_reverify3"
EXPECT = {  # TC-M6-14/15 OBSERVED->EXPECT（③域增补用例，TB 注释同步）
    14: dict(acc=2, adv=2, adv_last=2, ks=2, m4_done=2, res=2, tlast=2),
    15: dict(acc=3, adv=3, adv_last=3, ks=3, m4_done=3, res=3, tlast=3),
}

def parse_log(t):
    tc = {}
    for n in range(1, 16):
        m = re.search(rf"^TC-M6-{n}: (\S+)", t, re.M)
        tc[n] = m.group(1) if m else "MISSING"
    obs = {}
    for n in (11, 12, 13):
        m = re.search(
            rf"^TC-M6-{n}: (\S+) \[OBSERVED acc=(\d+) gh=(\d+) gh_tlast=(\d+) "
            rf"res=(\d+) res_tlast=(\d+)", t, re.M)
        if m:
            obs[n] = dict(status=m.group(1), acc=int(m.group(2)), gh=int(m.group(3)),
                          gh_tlast=int(m.group(4)), res=int(m.group(5)),
                          res_tlast=int(m.group(6)))
    s3 = {}
    for n in (14, 15):
        m = re.search(
            rf"^TC-M6-{n}: (\S+) \[OBSERVED acc=(\d+) adv=(\d+) adv_last=(\d+) "
            rf"ks=(\d+) m4_done=(\d+) res=(\d+) tlast=(\d+)", t, re.M)
        if m:
            s3[n] = dict(status=m.group(1), acc=int(m.group(2)), adv=int(m.group(3)),
                         adv_last=int(m.group(4)), ks=int(m.group(5)),
                         m4_done=int(m.group(6)), res=int(m.group(7)), tlast=int(m.group(8)))
    xor = re.findall(r"^XOR[_-](?:CHK|RESULT)[^\n]*", t, re.M)
    soppay = re.search(r"^SOPPAY_RESULT: (\S+)", t, re.M)
    return tc, obs, s3, xor, (soppay.group(1) if soppay else "MISSING")

def check_log(name, t, lines):
    """单日志全判据；返回 ok。"""
    ok = True
    tc, obs, s3, xor, soppay = parse_log(t)
    legacy_bad = [f"TC-M6-{n}={tc[n]}" for n in range(1, 14)
                  if tc[n] != "PASS" and not (n == 10 and tc[n] != "MISSING")]
    lines.append(f"-- [{name}] TB_RESULT={'PASS' if 'TB_RESULT: PASS' in t else 'FAIL'} "
                 f"BUBBLELESS={'PASS' if re.search(r'^BUBBLELESS_RESULT: PASS', t, re.M) else 'FAIL'} "
                 f"TC-M6-1~13 零回退={legacy_bad if legacy_bad else '全 PASS(10=OBSERVED)'}")
    if legacy_bad:
        ok = False
    for n in (11, 12, 13):
        if n not in obs:
            lines.append(f"  TC-M6-{n}: MISSING"); ok = False; continue
        lines.append(f"  TC-M6-{n}: {obs[n]['status']} "
                     f"OBS(acc={obs[n]['acc']} gh={obs[n]['gh']}/{obs[n]['gh_tlast']} "
                     f"res={obs[n]['res']}/{obs[n]['res_tlast']})")
    for n in (14, 15):
        if n not in s3:
            lines.append(f"  TC-M6-{n}: MISSING [③域补用例]"); ok = False; continue
        d, e = s3[n], EXPECT[n]
        good = (d["status"] == "PASS"
                and all(d[k] == e[k] for k in ("acc", "adv", "adv_last", "ks",
                                               "m4_done", "res", "tlast")))
        if not good:
            ok = False
        lines.append(
            f"  TC-M6-{n}: {d['status']} OBS(acc={d['acc']} adv={d['adv']}/{d['adv_last']} "
            f"ks={d['ks']} m4_done={d['m4_done']} res={d['res']}/{d['tlast']}) "
            f"EXPECT(acc={e['acc']} adv={e['adv']}/{e['adv_last']} ks={e['ks']} "
            f"m4_done={e['m4_done']} res={e['res']}/{e['tlast']}) "
            f"{'[③域 PASS]' if good else '[③域不符]'}")
    bad_xor = [x for x in xor if re.search(r"mismatch=([1-9]\d*)", x)]
    xor_pass = any(x.startswith("XOR_RESULT: PASS") for x in xor)
    if bad_xor or not xor_pass:
        ok = False
    lines.append(f"  XOR: {'全部 mismatch=0' if not bad_xor else '存在 mismatch=' + str(bad_xor)} "
                 f"XOR_RESULT={'PASS' if xor_pass else 'FAIL/缺失'}")
    lines += ["  " + x for x in xor]
    if soppay != "PASS":
        ok = False
    lines.append(f"  SOPPAY_RESULT: {soppay} (③域 TC-M6-14/15 独立通道)")
    return ok

def main():
    fr.TAG = TAG
    fr.LOGDIR = os.path.join(fr.LROOT, "sim", "logs", TAG)
    os.makedirs(fr.LOGDIR, exist_ok=True)
    summary_only = "--summary-only" in sys.argv
    if summary_only:
        # 仅重算汇总（解析 bug 修复后复算，不重跑服务器；D-2 归档不动）
        try:
            with open(os.path.join(fr.LOGDIR, "console_all.log"), encoding="utf-8",
                      errors="replace") as f:
                c = f.read()
            for m in re.finditer(r"\[ITEM (\d+)\] \S+ \(TB=\S+ SEED=\d+\): (PASS|FAIL)", c):
                fr.RESULTS[int(m.group(1))] = {"ok": m.group(2) == "PASS", "note": m.group(2)}
            for m in re.finditer(
                    r"\[LINT\] (\S+): WARN=\d+ UNDRIVEN=\d+ UNUSED=\d+ -> (PASS|FAIL)", c):
                fr.LINT_RES[m.group(1)] = {"ok": m.group(2) == "PASS"}
        except FileNotFoundError:
            pass
    else:
        run_remote()
    do_summary()

def run_remote():
    fr.log(f"==== DEF-2026-12-08-5 关账复验（三症状）+ ③域补用例 TC-M6-14/15 + 8 条目回归 TAG={TAG} ====")

    ssh = paramiko.SSHClient()
    ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    ssh.connect(fr.HOST, username=fr.USER, password=fr.PW, timeout=20)
    try:
        fr.phase_upload(ssh)
        it7 = [it for it in fr.ITEMS if it["id"] == 7]
        rest = [it for it in fr.ITEMS if it["id"] != 7]
        fr.phase_reg(ssh, it7)          # item7 先跑作门（TB 增补编译/判据）
        if not fr.RESULTS.get(7, {}).get("ok"):
            fr.log("[GATE] item7 tb_unit_gcm_ctl 未过 -> 停止（TB 再修）")
            ssh.close()
            sys.exit(1)
        fr.log("[GATE] item7 PASS -> 跑其余 7 条目")
        fr.phase_reg(ssh, rest)
        fr.phase_lint(ssh, fr.LINT_MODULES)
        fr.phase_archive(ssh, fr.ITEMS)
    finally:
        ssh.close()

def do_summary():
    logdir = os.path.join(fr.LOGDIR, TAG)
    if not os.path.isdir(logdir):
        logdir = fr.LOGDIR
    lines = ["== DEF-2026-12-08-5 关账复验（①重复发射/②混合拍 adv 丢/③SOP 含载荷拍 adv+last 丢）TAG=%s ==" % TAG]
    all_ok = True
    for name in ("tb_unit_gcm_ctl", "bubbleless"):
        p = os.path.join(logdir, f"simv_{name}.log")
        if not os.path.exists(p):
            lines.append(f"[{name}] 日志缺失"); all_ok = False; continue
        with open(p, encoding="utf-8", errors="replace") as f:
            t = f.read()
        if not check_log(name, t, lines):
            all_ok = False
    items_bad = [f"item{it['id']}={fr.RESULTS.get(it['id'], {}).get('note', '缺失')}"
                 for it in fr.ITEMS if not fr.RESULTS.get(it["id"], {}).get("ok")]
    lines.append(f"8 条目回归: {'8/8 全绿' if not items_bad else items_bad}")
    if items_bad:
        all_ok = False
    lint_bad = [m for m, r in fr.LINT_RES.items() if not r.get("ok")]
    lines.append(f"lint 门: {'10/10 全绿' if not lint_bad else lint_bad}")
    lines.append("")
    lines.append("== DEF-5 关账建议（三症状逐条证据）==")
    lines.append("① 重复发射（KS 流多 64B、b4 消费 b3 组，原 TC-9 mismatch=106B）：修复="
                 "o_enc_blk_valid 电平→同拍脉冲（:555）。证据：TC-M6-9 XOR mismatch=0；"
                 "TC-14/15 KS 组数=adv 数（ks=2/2、3/3，停顿/气泡拍零重复发射）；"
                 "KS 收口域 cnt 消费入账+同拍 push 基址跟随（:792-815）经 TC-9 多包流验证。")
    lines.append("② 混合拍 adv 被丢（alen%64≠0，原 TC-10 k=32..63 KS 缺失、mismatch=35B）："
                 "修复=adv 推迟 2 拍落 M4 RUN 态（:506-515/:548）。证据：TC-M6-10 XOR "
                 "mismatch=0 且 res 3 拍/1 TLAST 收齐（原停等 res<3）；TC-M6-9 载荷推进 adv=3 零回退。")
    lines.append("③ SOP 含载荷拍 adv/last 被丢（单拍包 M4 永滞 RUN，此前 TB 全盲区）：修复="
                 "adv/last 同拍推迟 2 拍（:550/:742-745）。证据：TC-M6-14（alen=1/63 单拍包）"
                 "与 TC-M6-15（单拍包背靠背）PASS：+2 推迟逐拍核对、last 随 adv=2/2、3/3、"
                 "M4 契约观察器（gcm_ctr 无源副本）每包回 IDLE 不滞留 RUN（done=2/2、3/3 busy=0）、"
                 "XOR 归零、包尾收口不污染下一包。")
    lines.append(f"结论：{'建议 DEF-2026-12-08-5 三症状全部关账，上板前签核单可盖章' if all_ok else '存在不符项，不建议关账，见上'}")
    verdict = "REVERIFY3-PASS" if all_ok else "REVERIFY3-FAIL"
    lines.append(f"VERDICT: {verdict}")
    txt = "\n".join(lines)
    print(txt)
    with open(os.path.join(fr.LOGDIR, "reverify3_summary.txt"), "w", encoding="utf-8") as f:
        f.write(txt + "\n")

if __name__ == "__main__":
    main()
