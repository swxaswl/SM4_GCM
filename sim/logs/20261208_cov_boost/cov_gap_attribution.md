# D-2026-12-08-7 覆盖率缺口逐 bin 归因表（源=8 份 urg modinfo.txt 逐 bin 提取，见 cov_gap_bins.md）
# 归因代码：A=功能可激励·已补用例（本次）；B=功能可激励·预算内未做（列计划用例）；
#           C1=TB 自检 FAIL 臂（与「[TESTCASE] FAIL=0」判据冲突，负向测试不可入回归）；
#           C2=plusarg 缺省守卫 else（需运行期 +GOLDEN_FILE/+LOCK_FILE，Makefile 无注入通道，红线不动 Makefile）；
#           C3=FSM default 自恢复臂（状态编码全覆盖，结构死分支）；C4=环境恒满足守卫（golden/解析恒成立）；
#           C5=ICD 节拍约定外激励才可达；C6=golden 数据缺失（期望值红线禁自造）；C7=ICD 恒 OKAY 响应。
# 注：TB 缺陷大头为 C1（自检反向臂）；行号以补强后 TB 版本为准（gcm_ctr）/原始版本（其余，未动）。

## 1. 份 urg_tb_unit_gcm_ctr（branch min 51.11 份；已补强复测，见 cov_boost_summary.md）
### tb_unit_gcm_ctr（补强前 br 48.39/cond 50.00）
| bin（行/表达式） | 未覆盖组合 | 归因 | 依据/说明 |
|---|---|---|---|
| L190 (nblk==0) | '1' | **A（已闭）** | TC-COV-2A run_packet(nblk=0) |
| L511/636 tail_hex (r.len()>nchars) | 短入参假臂 | **A（已闭）** | TC-COV-4 tail_hex(TAG,32) |
| L275/277 $value$plusargs 守卫 | MISSING_ELSE | C2 | 显式传 plusarg 才可达 |
| L300 if(found) | else | C4 | golden 恒含 GCM-D01（76 条已核） |
| L484 if(vd1!=null) / L490/491 if(vr1/vd9!=null) | else | C4 | golden 恒含 D01/R001/D09 |
| L102/114/147/156/348/461/484/495/636 tc_verdict*、smoke_check/verdict、汇总 | FAIL/err 臂 | C1 | 仅比对失败进入 |
| L486 (n1==0) | '1' | C6 | golden 无 PT_LEN=0 向量→转小高增补后可激励 |
### \LIB_RTL.gcm_ctr（补强前 br 57.14/cond 81.58/fsm 50）
| bin | 未覆盖组合 | 归因 | 依据/说明 |
|---|---|---|---|
| L138 (i_iv_wr && sid_eq) / !(…) / (sid_eq) | (1,0)(1,1)、eq=0、抑制臂 | **A（已闭）** | TC-COV-3A/3B 同拍同流/异流 IV 写+包启动〔②-6〕 |
| L192 (w_state==ST_CTR_OVF) | '1' | **A（已闭）** | TC-COV-1 payload_blocks=2^32-1〔答 1.8〕 |
| L194 (RUN && blk_rem>=1) | (1,0) RUN 且 rem=0 | **A（已闭）** | TC-COV-2B 0 块载荷 |
| FSM ST_CTR_OVF 态 / L120 payload>MAX 臂 | 未达 | **A（已闭）** | TC-COV-1 |
| 分支组 -7-（RUN 态 i_blk_adv=0 气泡拍） | Not Covered | B | 计划用例：RUN 态插入 1 拍气泡（gcm_ctr 冒烟尾部加 1 拍等待即可） |
| 分支组 RUN `1 0 0`（L161 三目 w_blk_rem>4 假臂，adv≠last 且 rem≤4） | Not Covered/('0') | C5 | 需 beat 数>ceil(n/4) 的超前推进，ICD 节拍约定外 |
| 分支组 case default 非法态自恢复臂 | Not Covered | C3 | 2b 状态 4 编码（IDLE/J0/RUN/OVF）全合法，default 结构死分支 |

## 2. 份 urg_tb_unit_sm4_key_exp（line min 89.59 份；未动）
| bin | 归因 | 说明 |
|---|---|---|
| TB L252 (fd==0) '1' | C4 | golden 文件恒可打开 |
| TB L265 (in_rec&&id 匹配&&!got) 3 组合 | C1/C4 | 解析守卫（记录恒完整） |
| TB L355 (n!=RK_NUM)、L631/L636 (n_old/n_new==RK_NUM) 系列 | C1 | KS 长度不符报错臂（负向注入与判据冲突） |
| TB L185 (addr!=exp) '1'、L535/667 (mism==0) '0' | C1 | 比对失败臂 |
| TB 全部 63 行未覆盖行/22 个分支位 | C1/C4 为主 | 同上模式（sb.fail 反向臂 + 解析守卫） |
| DUT L490 (H_CALC && cnt!=0 && cnt<=RK) (0,1,1) | B | 计划用例：H 计算段计数边界（重载打断 H_CALC） |
| DUT L555/L116 分支组 13 bin | B/C3 待细分 | 计划逐 bin 复核（key_exp FSM 臂 + 装载握手） |

## 3. 份 urg_tb_unit_sm4_enc_core（未动；br 92.96）
| bin | 归因 | 说明 |
|---|---|---|
| TB 28 分支 bin（L195/419~538 等） | C1/C4 | 自检反向臂 + 解析守卫（同上模式） |
| DUT L426 (rk_load_valid && w_load_ready) (1,0) | B | 计划：装载 valid 先于 ready 反压 |
| DUT L501 (blk_adv && blk_valid!=0) 组合 | B | 计划：adv 与通道有效位的 4 种组合激励 |
| DUT L543 (w_enc_valid[RK_NUM]!=0) '1' | B | 计划：满 32 级流水发射场景 |

## 4. 份 urg_tb_unit_ghash_core（branch 70.00 / cond 72.63，重点 TB；未动）
### tb_unit_ghash_core（br 53.33/cond 48.28）/ tb_unit_ghash_tag（br 51.11/cond 50）
| bin | 归因 | 说明 |
|---|---|---|
| L472/540 (vec_only!="\0") '1'、L522/553 脉冲计数、L531/573/581 (mism==0) '0' | C1/C4 | 比对失败臂 + 多流向量恒有 |
| L267~274 tag_pulse_cnt 边界 | C1 | tag 脉冲计数防御臂 |
| TB 22~28 分支 bin（L189~593 等） | C1/C4 为主 | 自检反向臂模式 |
### \LIB_RTL.ghash_core（cond 161 bin 中 22~28 未覆盖，cond min 主贡献）
| bin | 归因 | 说明 |
|---|---|---|
| L228/L560/L595/L600 (i_blk_adv && o_blk_ready) 各组合 (0,1)(1,0)(1,1,0)… | B | 计划用例：ready/valid 独立反压组合（ghash 反压流已有 throttle 基础设施，可扩组合矩阵） |
| L583/L607 (aad_left==0 && data_left==0 && …) 4 输入单真组合 | B | 计划：纯 AAD / 纯 PT / 全空 载荷组合 |
| L610 (aad_left==0 && state==AAD) (0,1)(1,0) | B | 计划：0 长 AAD 分段 |
| L222 ST_GH_REJ 相关组合 | B | 计划：i_tuser 错误标记触发 REJ 路径 |
| L349 (head_done && gap==0 && asm>=head_k) (1,1,0) | B | 计划：头部不足 1 拍收齐边界 |
| L605/606 (tlast_r \|\| tlast) (1,0) 等 | B | 计划：背靠背包 tlast 重叠边界 |
| L638 (tag_done_r && tag_exp_v) (0,1) | B | 计划：期望 tag 先于计算完成到达 |
| L648 (beat_use && rep_n!=0) (1,0) | B | 计划：重复拍且 rep_n=0 边界 |
| L319 多输入单假组合 ×5 | B | 计划：覆盖矩阵（同 L228 系） |

## 5. 份 urg_tb_unit_gcm_regs（重点 TB；未动，br 86.41/cond 86.81）
| bin | 归因 | 说明 |
|---|---|---|
| TB L248/313 do-while (awready&&wready) (0,1)(1,0) | B | 计划用例：AW/W 握手分离到达（wready 先/awready 先） |
| TB L197/210/219/235/426/431/432/451/458/813 反向臂 | C1/C7 | 比对失败臂 + b_resp_check：ICD §7.3 恒 OKAY，非 OKAY 响应不可发生 |
| DUT L269 ((!aw_got_q)&&awvalid) (0,1) | B | 计划：awvalid 在 aw 已登记后再来（超界 AW） |
| DUT L273 ((!w_got_q)&&wvalid) (0,1) | B | 计划：同上（超界 W） |
| DUT L293 (bvalid&&bready) (0,1)(1,0) | B | 计划：写响应反压（bready 延后/提前撤） |
| DUT L297 (rvalid&&rready) (0,1)(1,0) | B | 计划：读数据反压 |
| DUT L230/310 分支组 4 bin | B/C1 待细分 | 与上握手场景联动 |

## 6. 份 urg_tb_unit_gcm_ctl __s1/__s2（重点 TB；未动，br 83.5~83.8/cond 75.6~77.4）
| bin | 归因 | 说明 |
|---|---|---|
| TB L234/769/892/906/914/196/286/398/520 反向臂 | C1 | 自检 FAIL 臂模式 |
| DUT L256 (w_acc&&sop) (1,0)、L295/298 (w_acc&&tlast) 组合 | B | 计划：accept 与 sop/tlast 的组合矩阵（背靠背/尾包重叠） |
| DUT L261/262 三目 (br_last?DONE:REJ) '1'、(e3\|\|e5) (0,1)、(br_last?DONE:DROP) '0' | B | 计划：E3/E5 错误注入 + 带 last 的错误包 |
| DUT L265 (cur_alen!=0) '0' | B/C6 | 0 长 AAD；golden 向量多为 AAD≥1，可由 TB 合成驱动（协议期望取自 ICD） |
| DUT L310 tag_match 4 输入 4 单假组合 | B | 计划：tag 错配/异流 tag/迟到 tag 组合 |
| DUT L372/424 (w_acc&&sop&&IDLE) 3 组合 | B | 计划：非空闲态收包拒绝场景 |
| DUT L385 (j_e3\|\|j_e5) (0,1) | B | 计划：J0 阶段错误单码注入 |
| DUT L501/514 (j0_valid&&!j0_pend) (1,0)(1,1) | B | 计划：J0 无待发/有滞留边界 |
| DUT L565/578 ((head_need<=ks_cnt)\|\|(head_need==0)) (0,1) | B | 计划：头部需求超 KS 计数边界 |
| DUT L660/673 (w_infl[*]==0 && …) 多输入组合 ×5~6 | B | 计划：4 流 inflight 计数并行消退组合 |
| DUT 其余 ~100 cond bin（8 份合计） | B 为主 | 同类组合扩展，见 cov_gap_bins.md 逐条 |

## 7. 方法与残余风险
- 逐 bin 原始数据：cov_gap_bins.md（8 份 modinfo 全量提取，含每条 EXPRESSION 未覆盖组合）。
- gcm_ctr 份为精确逐 bin 归因（已对照 RTL/TB 源码）；其余份中 TB 反向臂为「模式归因」（同一自检风格批量核对），DUT bin 已逐条列因；key_exp DUT L555/116、gcm_regs L230/310 等少数分支组受文本报告粒度限制标「待细分」，后续逐 bin 复核不改变本表大类结论。
- 剩余差值与放行建议：见 cov_boost_summary.md + cov_structural_exemptions.md。
