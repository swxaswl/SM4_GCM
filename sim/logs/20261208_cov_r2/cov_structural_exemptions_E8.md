# D-2026-12-08-9 结构性豁免清单 终版（书面风险放行引用件）
# 依据：③-10 门禁「行/分支/条件 ≥90%，未达标书面风险放行」；判据零改动；本清单只解释
# 「为何不可达」，不改判据。TB 行号以各 TB 当前版本为准。E1~E7 沿用 D-2026-12-08-7 版
#（原文见 sim/logs/20261208_cov_boost/cov_structural_exemptions.md），E8 为本轮新增。

## E1 TB 自检反向臂（FAIL/err 臂）——全工程最大单一缺口（8 份合计 ~90+ bin）
- 不可达原因：仅比对失败/解析失败进入（sb.fail/smoke_check 反向臂）。受回归判据
  「[TESTCASE] FAIL=0 且 TB_RESULT: PASS」约束，负向测试不可入回归。
- 处置：豁免；残余风险=自检代码本身未被双向验证，靠 TC-PARSE-3~6 负向解析用例对冲。
- 影响：分支 min（gcm_ctr 份 63.27%）与条件 min（gcm_ctl__s2 份 75.58%）残差主因。

## E2 plusarg 缺省守卫 MISSING_ELSE（需 +GOLDEN_FILE/+LOCK_FILE 显式传入才可达；
##    Makefile 无注入通道，红线不动 Makefile）。豁免。

## E3 FSM default 非法态自恢复臂（gcm_ctr 2b 四编码全合法，结构死分支）。豁免。

## E4 环境恒满足守卫（golden 恒可打开/记录恒完整/目标 ID 恒存在）。豁免。

## E5 ICD 节拍约定外才可达（gcm_ctr L161 假臂需超前推进；同类协议违例激励不入签核）。豁免。

## E6 golden 数据缺失（期望值红线禁自造）：0 长 PT/0 长 AAD 向量缺失；
##    本轮确认延伸至 ghash L588/L607 单真组合、L610 (aad_left==0)、L324 单真组合、
##    L583 全空载荷组合——均需 0 长 AAD/PT 或长度不一致形状，golden 76 条均 AAD≥1/PT≥1。
##    处置：转小高增补向量后可激励（非验证侧可单方关闭）。

## E7 ICD 恒 OKAY 响应（gcm_regs b_resp_check 非 OKAY 臂，ICD §7.3 不可生成）。豁免。

## E8（本轮新增）ghash_core REJ 态结构组合
- bin：\LIB_RTL.ghash_core L600 (i_blk_adv && o_blk_ready && i_tlast) 组合 (1,0,1)；
  L222 ((w_state==ST_GH_REJ) || (!i_tuser[0]) || w_h_ready) 组合 (1,0,0)。
- 不可达原因：o_blk_ready 表达式在 REJ 态恒 1（(w_state==ST_GH_REJ) 首析取项），
  故 L600 ready=0 组合不可达；L222 (1,0,0) 需 REJ 态到达 SOP 拍且 H 未就绪，
  而 REJ 吞流至 TLAST 后回 IDLE，SOP 打断 REJ 只在 err 包缺 TLAST（协议违例）时发生。
- 依据：rtl/ghash_core/ghash_core.sv L222-228（ready 表达式）、L597-602（REJ 臂）。
- 处置：豁免（结构性）；建议以 SVA 断言「REJ 态 → o_blk_ready==1」作替代证据。

## 汇总口径
- 豁免 bin 不计入「功能可激励」缺口。本轮 B 类大户闭合情况见
  sim/logs/20261208_cov_r2/cov_closure_report.md。
- 本清单供经理汇总走③-10「书面风险放行记录」；豁免不等于已验证，残余风险逐条如上。
