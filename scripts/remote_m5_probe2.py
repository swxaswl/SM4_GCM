# -*- coding: utf-8 -*-
"""remote_m5_probe2.py — 定性探查（只读）：
1) sm4_key_exp：TC-KEY-1 观测点 act 是否=旧钥 KAT RK（DEF-3 生效时序歧义 vs 新缺陷）
2) ghash_tag：DEC 失败前后完整上下文
"""
import paramiko

HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
RROOT = "/home/songwenlong/work/SM4_GCM"

CMDS = [
    # KAT 旧钥 RK[0]/RK[31] 与换钥新钥期望（[GOLDEN]/[KAT] 头部打印）
    f"grep -E 'RK\\[0\\]=|RK\\[31\\]=|GCM-D05|KEY=' {RROOT}/sim/vcs_work/log/reg_tb_unit_sm4_key_exp.log | head -n 20",
    # TC-KEY-1 [KEY1] 阶段与观测点上下文（失败前最后 40 行 KEY1 相关）
    f"grep -E '\\[KEY1\\]|\\[TEST\\]|not atomic|观测点' {RROOT}/sim/vcs_work/log/reg_tb_unit_sm4_key_exp.log | tail -n 40",
    # ghash_tag：DEC 失败点前后 ±8 行完整上下文
    f"grep -n -B8 -A2 'DEC' {RROOT}/sim/vcs_work/log/reg_tb_unit_ghash_tag.log | tail -n 80",
]

c = paramiko.SSHClient()
c.set_missing_host_key_policy(paramiko.AutoAddPolicy())
c.connect(HOST, username=USER, password=PW, timeout=15)
for cmd in CMDS:
    print(f"[CMD] {cmd}", flush=True)
    _, out, err = c.exec_command(f"source /opt/tools/synopsys/env.sh >/dev/null 2>&1; {cmd}", timeout=120)
    print(out.read().decode("utf-8", "replace"), flush=True)
    e = err.read().decode("utf-8", "replace")
    if e.strip():
        print("[STDERR]", e, flush=True)
c.close()
