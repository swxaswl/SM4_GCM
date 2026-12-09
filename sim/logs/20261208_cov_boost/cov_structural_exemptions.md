# D-2026-12-08-7 结构性豁免清单（书面风险放行引用件）
# 依据：③-10 门禁「行/分支/条件 ≥90%，未达标书面风险放行」；判据零改动；本清单只解释「为何不可达」，不改判据。
# 每项：bin → 不可达原因 → 依据 → 建议处置。TB 行号以补强后 tb_unit_gcm_ctr 为准（其余 TB 未动）。

## E1 TB 自检反向臂（FAIL/err 臂）——全工程最大单一缺口（8 份合计 ~90+ bin）
- 代表 bin：tb_unit_gcm_ctr L102/114/147/156/348/461/484/495/636；sm4_key_exp L185/355/535/667 等；
  sm4_enc_core L195~538 系；ghash_core/ghash_tag L267~581 系；gcm_regs L197~813 系；gcm_ctl L234~914 系。
- 不可达原因：这些分支仅在「比对不匹配 / 解析失败」时进入（sb.fail/smoke_check 反向臂）。受回归判据
  「[TESTCASE] FAIL=0 且 TB_RESULT: PASS」约束，任何让其命中的负向测试都会使回归 FAIL，不可入回归。
- 依据：doc/verification_matrix.md〔R4.4/TC-LANG-2〕PASS 判据；PROJECT_RULES §7.2 自检要求（失败必须报错）。
- 处置：豁免（判据与覆盖率天然冲突）；若需覆盖，只能在**独立负向验证会话**（不入签核回归、单独判定期望=报错）
  中执行，覆盖率不并入本口径。残余风险：自检代码本身未被双向验证，靠 TC-PARSE-3~6 负向解析用例部分对冲。

## E2 plusarg 缺省守卫 MISSING_ELSE
- bin：tb_unit_gcm_ctr L275/277（+其余 TB 同构守卫）。
- 不可达原因：仅当运行期显式传 +GOLDEN_FILE/+LOCK_FILE 时进入；Makefile SIMV_OPTS 无 plusarg 注入通道，
  修改 Makefile 属本次红线（不改 sim/Makefile）。
- 处置：豁免；后续可在 Makefile 变更流程中增加 EXTRA_SIMV_ARGS 后一次性关闭。

## E3 FSM default 非法态自恢复臂（gcm_ctr case default）
- bin：\LIB_RTL.gcm_ctr always_ff 分支组「case default」。
- 不可达原因：w_state 为 2b，4 个编码 IDLE/J0/RUN/OVF 均为合法态，default 为结构死分支（规则 §4.3 自恢复防御）。
- 依据：rtl/gcm_ctr/gcm_ctr.sv L116-183 状态编码表（2'd0~2'd3 全用）。
- 处置：豁免（仿真不可达）；建议以形式/SVA 证明「复位后 w_state 始终∈合法态」作为替代证据（本次无形式工具，见风险）。

## E4 环境恒满足守卫
- bin：tb_unit_gcm_ctr L300 if(found)、L484/490/491 if(vec!=null)；sm4_key_exp L252 (fd==0)、L265 解析守卫；
  ghash TB vec_only 系；sm4_enc_core 同构。
- 不可达原因：golden 文件恒可打开、76 条记录恒完整、GCM-D01/R001/D09 恒存在（已实测），守卫假臂需破坏环境
  （删文件/删向量），属环境故障注入而非功能场景。
- 处置：豁免；golden 完整性由 TC-PARSE-2/7（ID 唯一 + 版本指纹）持续把关。

## E5 ICD 节拍约定外才可达
- bin：\LIB_RTL.gcm_ctr L161 三目 (w_blk_rem>4) 假臂（分支组 RUN `1 0 0`）。
- 不可达原因：beat 数 = ceil(n/4) 且末拍带 i_blk_last 时，非末拍推进必然 rem>4（n=4m 时 rem≥8；n=4m+r 时
  rem=4+r>4）；假臂需「超前推进」（beat 数超过 ceil(n/4) 仍不带 last），违反 M4 节拍契约（doc/m4_gcm_ctr_rtl_selfcheck.md）。
- 处置：豁免；如需覆盖需协议违例激励，建议单独异常会话且不并签核。

## E6 golden 数据缺失（期望值红线禁自造）
- bin：tb_unit_gcm_ctr L486 (n1==0) '1'（PT_LEN=0 记录才进入）；gcm_ctl L265 (cur_alen==0) 部分场景。
- 不可达原因：tools/golden/vectors/gcm_vectors_v0.txt 76 条记录均 PT_LEN≥1（实测 grep 0 条）；红线
  「期望值只来自 golden/ICD」禁止 TB 自造 tag 期望。
- 处置：转小高（定点/参考模型）增补 0 长 PT/0 长 AAD 向量后即可激励（归属：golden 增补需求，非验证侧可单方关闭）。

## E7 ICD 恒 OKAY 响应
- bin：tb_unit_gcm_regs b_resp_check L235（resp!==RESP_OKAY 臂）。
- 不可达原因：ICD §7.3 寄存器从设备恒返 OKAY，非 OKAY 响应在本设计不可生成（除非注入协议违例）。
- 处置：豁免；AXI VIP/系统级联调阶段如有错误响应场景再覆盖。

## 汇总口径
- 上述豁免 bin 不计入「功能可激励」缺口；功能可激励缺口（B 类）见 cov_gap_attribution.md，均有计划用例。
- 本清单供经理汇总走③-10「书面风险放行记录」；豁免不等于已验证，残余风险逐条如上。
