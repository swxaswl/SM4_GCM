# -*- coding: utf-8 -*-
"""remote_m5_probe.py — M5 回归日志探查（只读，不改服务器任何文件）"""
import paramiko

HOST, USER, PW = "10.10.30.100", "songwenlong", "y"
RROOT = "/home/songwenlong/work/SM4_GCM"

CMDS = [
    # ghash_core：DEC 三用例 + 汇总
    f"grep -E '\\[TESTCASE\\]|DEC|TB_RESULT|GCM1|比对点' {RROOT}/sim/vcs_work/log/reg_tb_unit_ghash_core.log | tail -n 40",
    # sm4_key_exp：用例结果 + 首个失败
    f"grep -E '\\[TESTCASE\\]|TB_RESULT|TC-KEY-1|TC-ALG-2|FAIL|not atomic|观测点|不一致' {RROOT}/sim/vcs_work/log/reg_tb_unit_sm4_key_exp.log | tail -n 60",
    # ghash_tag：联合链
    f"grep -E '\\[TESTCASE\\]|TB_RESULT|FAIL|不一致|o_j0|o_h_we|TAG|GCM1' {RROOT}/sim/vcs_work/log/reg_tb_unit_ghash_tag.log | tail -n 60",
    # 另两 TB 确认行
    f"grep -E '\\[TESTCASE\\]|TB_RESULT' {RROOT}/sim/vcs_work/log/reg_tb_unit_gcm_ctr.log {RROOT}/sim/vcs_work/log/reg_tb_unit_sm4_enc_core.log",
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
