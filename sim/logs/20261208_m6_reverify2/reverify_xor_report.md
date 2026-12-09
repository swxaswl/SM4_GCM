# DEF-2026-12-08-4 复验 + payload XOR 比对 报告（2026-12-08，小孙）
## 结论
1. DEF-4 复验 **PASS**：TC-M6-11/12/13 全部 FAIL→PASS（OBS=EXPECT），TC-M6-1~10 零回退，回归 8/8 绿。
2. XOR 比对（新增观测，判据零改动）：**零气泡域（DEF-4 收口域）完全干净**——TC-M6-11/12/13 新增
   mismatch=0（cmp 640B）、resid=0；但 TC-M6-9/10 域报 mismatch=106，**如实报错不放行**：
   - TC-M6-9（多包流，alen=128/192）：第 2 包载荷拍 b4 的 KS 字节缺失×64+值不符×7。
       按 KS 图案 {96'h0,8'(m),24'(cyc)} 反推：DUT b4 消费的是 b3 的 KS（cyc 低字节 7b 而非 7d）
       ⇒ b3/b4 keystream 推进域错位 → 载荷 XOR 静默数据错，**新缺陷候选**（多包流，非零气泡）。
   - TC-M6-10（混合段 alen=96%64≠0）：混合拍载荷字节 k=32..63 KS 缺失×32+值不符×3
       ⇒ 正是 DEF-3 根因「混合段载荷 XOR 静默数据错」未收口证据，按任务要求标注：**不通**。
## 证据（sim/logs/20261208_m6_reverify2/，服务器 10.10.30.100 VCS V-2023.12）
- reverify_summary.txt：TC-M6-11 res=4/2、12 res=2/1、13 res=4/2（OBS=EXPECT [基线->PASS]）；
  TB_RESULT/BUBBLELESS_RESULT 均 PASS（SEED=1/2 两份一致）；TC-M6-1~10 回退=无。
- 8 条目回归：gcm_ctr/sm4_key_exp/sm4_enc_core/ghash_core/ghash_tag/gcm_regs/gcm_ctl/bubbleless
  全 PASS；lint 10 模块 WARN/UNDRIVEN/UNUSED=0；manifest_md5.txt 存证 RTL/TB 版本。
- XOR-CHK（SEED=1/2 两份相同）：TC-9 mismatch=71、TC-10 +35、TC-11/12/13 +0，cmp=1344B。
## 已尝试
- XOR 比对器两版均报同一 106 字节（v1 按 pid 分队列+adv 归属 FIFO；v2 镜像 RTL 全局 w_ks_mem
  单字节 FIFO+TLAST 收口同拍保留）→ 排除 TB 归属建模差异，指向 DUT 侧 KS 推进/收口域。
- 判据零改动：XOR 为独立 xor_err 通道，TB_RESULT/BUBBLELESS_RESULT/nb_err 均未动；未改 RTL。
## 三单关账建议（供小豪复审）
- DEF-2026-12-08-1：可关（TC-M6-1~8 PASS、SOP 仅 IDLE 接纳、零回退×2 轮）。
- DEF-2026-12-08-2：可关（TC-M6-9 AAD 多拍掩码基址=0、原文直通 PASS、adv=3 res=8/2）。
- DEF-2026-12-08-4：可关（11/12/13 OBS→EXPECT 全转 PASS，且零气泡域 payload XOR 逐字节 0 不一致
  = framing+数据双确认）。
- DEF-3：症状误报关单维持，但**根因（混合段载荷 XOR）建议重开/延伸**——TC-M6-10 XOR mismatch=35。
## 风险/移交
- 新缺陷候选：多包流第 2 包载荷 keystream 错位（TC-M6-9 b3/b4），建议立 DEF-2026-12-08-5 派修；
  定位线索：w_ks_* 包尾收口与下一包 push 同拍/邻拍时的 wp/cnt 归零域（gcm_ctl.sv 787-791）。
- 上板前签核单暂不建议盖章：TC-M6-9/10 载荷数据域未闭合（静默数据错可见性检查已生效并命中）。
