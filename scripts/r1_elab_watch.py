# -*- coding: utf-8 -*-
"""R1 elaboration 补跑守护（D-2026-12-10-17 R1）：
urt2.flag 出现 -> 服务器 sim/ 下 make run_analysis run_elaboration 全链（D-10-14 教训，
vlogan 单跑漏 ICPD），结果落 sim/logs/20261210_r1_elab/ 并回写 DEF-2026-12-09-6 §13。
幂等：done 标记存在即空转退出。"""
import paramiko, os, sys, datetime

HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
RHOME = "/home/songwenlong/work/SM4_GCM"
LOC = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOGD = os.path.join(LOC, "sim", "logs", "20261210_r1_elab")
DONE = os.path.join(LOGD, "elab_done.flag")
DOC = os.path.join(LOC, "doc", "defect_DEF-2026-12-09-6_tail_packet_stranding.md")

os.makedirs(LOGD, exist_ok=True)
if os.path.exists(DONE):
    print("already done, noop")
    sys.exit(0)

def sh(s, cmd, timeout=1800):
    _, so, se = s.exec_command(cmd, timeout=timeout)
    return so.read().decode("utf-8", "replace") + se.read().decode("utf-8", "replace")

c = paramiko.SSHClient()
c.set_missing_host_key_policy(paramiko.AutoAddPolicy())
c.connect(HOST, username=USER, password=PW, timeout=30)
flag = sh(c, f"ls {RHOME}/*/urt2.flag {RHOME}/urt2.flag 2>/dev/null; echo ---; pgrep -c simv_tb_tp_measure || true")
if "urt2.flag" not in flag.split("---")[0]:
    ts = datetime.datetime.now().strftime("%H:%M:%S")
    print(f"[{ts}] urt2.flag not yet, wait. probe={flag.strip()[:120]}")
    c.close()
    sys.exit(0)

# flag 出现：全链 elaboration（不再有 simv_tb_tp_measure 在跑才动 make）
out = sh(c, f"pgrep -c simv_tb_tp_measure || true")
if out.strip() not in ("", "0"):
    print("simv_tb_tp_measure still running, defer:", out.strip())
    c.close()
    sys.exit(0)
res = sh(c, f"cd {RHOME}/sim && make run_analysis run_elaboration 2>&1 | tail -40; echo MAKE_EXIT=$?")
tail = sh(c, f"grep -nE 'Error|error-|Fatal' {RHOME}/sim/log/*.log {RHOME}/sim/*.log 2>/dev/null | head -10; echo GREP_DONE")
c.close()

with open(os.path.join(LOGD, "r1_elab.log"), "w", encoding="utf-8") as f:
    f.write(res + "\n--- error grep ---\n" + tail)
ok = ("MAKE_EXIT=0" in res) and ("Error" not in tail.replace("GREP_DONE", ""))
note = ("\n\n### 13.6 elaboration 补跑结果（自动守护补跑）\n"
        f"- 时间：{datetime.datetime.now().strftime('%Y-%m-%d %H:%M')}；urt2.flag 出现后 "
        "`cd sim && make run_analysis run_elaboration` 全链："
        + ("**PASS**（MAKE_EXIT=0、error grep 空）" if ok else f"**FAIL/待查**（见 sim/logs/20261210_r1_elab/r1_elab.log）")
        + "。日志：sim/logs/20261210_r1_elab/r1_elab.log。\n")
with open(DOC, "ab") as f:
    f.write(note.encode("utf-8"))
open(DONE, "w").write("ok=%s\n" % ok)
print("ELAB_DONE ok=%s" % ok)
