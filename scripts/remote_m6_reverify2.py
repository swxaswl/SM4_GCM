#!/usr/bin/env python3
# scripts/remote_m6_reverify2.py —— DEF-2026-12-08-4 修复后复验 + payload XOR 比对 + 全量回归
# （三单关账证据：DEF-1/2/4，供小豪复审引用）
# 复用 remote_full_regression.py 的 phase_upload/reg/lint/archive（judge 判据零改动），
# 归档 sim/logs/20261208_m6_reverify2/。本脚本只做编排 + 复验解析。
# 期望（对照 sim/logs/20261208_m6_bubbleless/def4_fail_baseline.md OBSERVED->EXPECT）：
#   TC-M6-11 res=1/res_tlast=0 -> res=4/2；TC-M6-12 -> res=2/1；TC-M6-13 -> res=4/2
#   XOR_RESULT: PASS（mismatch=0）；回归 8/8 全绿；TC-M6-1~10 零回退。
# 执行顺序：item7 先跑（TB 编译/判定快门），通过后跑 item1-6+8，最后 lint+archive。
import os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import paramiko
import remote_full_regression as fr

TAG = "20261208_m6_reverify2"
EXPECT = {  # def4_fail_baseline.md EXPECT 列
    11: dict(acc=4, gh=4, gh_tlast=2, res=4, res_tlast=2),
    12: dict(acc=5, gh=2, gh_tlast=1, res=2, res_tlast=1),
    13: dict(acc=6, gh=2, gh_tlast=1, res=4, res_tlast=2),
}

def parse_log(t):
    tc = {}
    for n in range(1, 14):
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
    xor = re.findall(r"^XOR-(?:CHK|RESULT)[^\n]*", t, re.M)
    return tc, obs, xor

def main():
    fr.TAG = TAG
    fr.LOGDIR = os.path.join(fr.LROOT, "sim", "logs", TAG)
    os.makedirs(fr.LOGDIR, exist_ok=True)
    fr.log(f"==== DEF-2026-12-08-4 复验 + XOR 比对 + 全量回归 TAG={TAG} ====")

    ssh = paramiko.SSHClient()
    ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    ssh.connect(fr.HOST, username=fr.USER, password=fr.PW, timeout=20)
    try:
        fr.phase_upload(ssh)
        it7 = [it for it in fr.ITEMS if it["id"] == 7]
        rest = [it for it in fr.ITEMS if it["id"] != 7]
        fr.phase_reg(ssh, it7)                      # 快门：TB 编译/判定错误立即暴露
        if not fr.RESULTS.get(7, {}).get("ok"):
            fr.log("[GATE] item7 tb_unit_gcm_ctl 未过 -> 停止（先修 TB 再复跑）")
            ssh.close()
            sys.exit(1)
        fr.log("[GATE] item7 PASS -> 跑其余 7 条目")
        fr.phase_reg(ssh, rest)
        fr.phase_lint(ssh, fr.LINT_MODULES)
        fr.phase_archive(ssh, fr.ITEMS)
    finally:
        ssh.close()

    # ---- 复验解析：item7(SEED=1) + item8(bubbleless SEED=2) ----
    # phase_archive 的 tgz 含 TAG/ 前缀 -> 解包后日志在 LOGDIR/TAG/ 嵌套层
    logdir = os.path.join(fr.LOGDIR, TAG)
    if not os.path.isdir(logdir):
        logdir = fr.LOGDIR
    lines = [f"== DEF-4 复验 + XOR 比对（对照 def4_fail_baseline.md）TAG={TAG} =="]
    all_ok = True
    for name in ("tb_unit_gcm_ctl", "bubbleless"):
        p = os.path.join(logdir, f"simv_{name}.log")
        if not os.path.exists(p):
            lines.append(f"[{name}] 日志缺失")
            all_ok = False
            continue
        with open(p, encoding="utf-8", errors="replace") as f:
            t = f.read()
        tc, obs, xor = parse_log(t)
        legacy_bad = [f"TC-M6-{n}={tc[n]}" for n in range(1, 11)
                      if tc[n] != "PASS" and not (n == 10 and tc[n] != "MISSING")]
        lines.append(f"-- [{name}] TB_RESULT={'PASS' if 'TB_RESULT: PASS' in t else 'FAIL'} "
                     f"BUBBLELESS={'PASS' if re.search(r'^BUBBLELESS_RESULT: PASS', t, re.M) else 'FAIL'} "
                     f"TC-M6-1~10 回退={legacy_bad if legacy_bad else '无'}")
        if legacy_bad:
            all_ok = False
        for n in (11, 12, 13):
            if n not in obs:
                lines.append(f"  TC-M6-{n}: MISSING")
                all_ok = False
                continue
            d, e = obs[n], EXPECT[n]
            ok = (d["status"] == "PASS" and d["res"] == e["res"]
                  and d["res_tlast"] == e["res_tlast"])
            if not ok:
                all_ok = False
            lines.append(
                f"  TC-M6-{n}: {d['status']} OBS(res={d['res']}/{d['res_tlast']}"
                f" acc={d['acc']} gh={d['gh']}/{d['gh_tlast']}) "
                f"EXPECT(res={e['res']}/{e['res_tlast']}) "
                f"{'[基线->PASS]' if ok else '[不符->如实报错]'}")
        lines += ["  " + x for x in xor]
        if any("XOR_RESULT: FAIL" in x for x in xor) or not any("XOR_RESULT" in x for x in xor):
            all_ok = False
    verdict = "REVERIFY-PASS" if all_ok else "REVERIFY-FAIL"
    lines.append(f"VERDICT: {verdict}")
    txt = "\n".join(lines)
    print(txt)
    with open(os.path.join(fr.LOGDIR, "reverify_summary.txt"), "w", encoding="utf-8") as f:
        f.write(txt + "\n")

if __name__ == "__main__":
    main()
