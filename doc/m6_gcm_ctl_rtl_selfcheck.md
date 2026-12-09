# M6 gcm_ctl RTL 自审清单（终稿）

> 模块：`rtl/gcm_ctl/gcm_ctl.sv`｜编制：小刘（RTL）｜日期：2026-12-07
> 依据：microarch_v0.3 §2 M6；D-2026-12-07-12/13/14/15；m6_gcm_ctl_concurrency_conflict_2026-12-07（采纳件）；小豪 P1~P3 接口契约（2026-12-15 同步）。
> 结论标记：**通过** / 不通过 / 风险留观（本次六维+命名维无「不通过」，2 项风险留观见 §7）。

## 1. 维度① 接口维 —— 通过

### 1.1 M6↔M7 接口核对（基准=rtl/gcm_axis_if/gcm_axis_if.sv 端口表，逐信号）

| M7 侧（i_res_* 入/o_core_* 出） | M6 侧 | 位宽 | 核对 |
|---|---|---|---|
| o_core_{enc,dec}_tdata/tkeep/tstrb/tlast/tuser/sop/pkt_byte_cnt/valid | i_blk_* 8 口 | 512/64/64/1/48/1/36/1 | ✅ |
| i_core_*_tready | o_blk_tready（反压不吞数据） | 1 | ✅ |
| i_res_*_tdata/tkeep/tlast/valid | o_res_tdata/tkeep/tlast/valid | 512/64/1/1 | ✅ |
| o_res_*_tready | i_res_tready | 1 | ✅ |
| i_res_*_concl（TLAST 拍 1=放行 0=丢弃） | o_res_concl | 1 | ✅ |
| i_res_enc_tag（TLAST 拍；DEC 无对应口） | o_res_tag（DEC 实例旁路清 0〔②-8〕） | 128 | ✅ |
| i_res_*_sid（D-13 会签项） | o_res_sid | 2 | ✅ |
| o_exp_tag_dec_valid/data/sid → M6 | i_exp_tag_valid/data/sid | 1/128/2 | ✅ |
| i_exp_tag_dec_ready | o_exp_tag_ready | 1 | ✅ |
| 描述符 起址/字节数/拍数 | M7 写侧内部生成（wr_ptr/字节计数）；M6 不产生 | — | ✅ 不重叠 |

- IF-6 o_verify_fail **归 M6**（微架构 §7 IF-6：ST_CTL_CMP→M10），M7 不带此口——已核对一致。
- o_tag_valid/o_tag_data/o_tag_sid 三线：**R-M6-2 暂保留，标注「接口评审待裁决」**（ICD IF-4/IF-7 契约不变前提下，交叉验证时定去留）。M7 Tag 经 i_res_enc_tag@TLAST 入 Tag FIFO 的主路径不受影响。

### 1.2 其余接口
- M4（gcm_ctr）：o_pkt_start/o_pkt_sid/o_pkt_payload_blocks/o_ctr_blk_adv/o_ctr_blk_last ↔ i_pkt_start/i_sid/i_payload_blocks/i_blk_adv/i_blk_last；回流 i_ctr_j0/i_ctr_j0_valid/i_ctr_blocks/i_ctr_valid/i_ctr_sid/i_ctr_err_len ✅
- M3（sm4_enc_core）：o_enc_blk_adv/data/valid/sid + o_j0_data/valid/sid（电平保持）↔ i_blk_*；回流 i_enc_blocks/valid/sid + i_j0_enc/valid/sid ✅（块序 [m*128]=块 m〔R-M6-4〕，M3 输出末级已按 (X35..X32) 标准序，keystream 字节序与 M5 同构）
- M5（ghash_core）：o_gh_blk_adv/data/valid/tlast/tuser/y_init + o_gh_j0_* ↔ i_blk_*/i_j0_*；i_gh_blk_ready/i_gh_tag_calc/valid/i_gh_phase/i_tag_match*/**i_gh_strm_ready（P1）** ✅
- M2：i_rk_bank_sel/i_rk_valid → o_ctx_idle/w_cur_bank 锁存（旧钥 bank〔②-6〕）✅
- cfg：i_cfg_mode/i_cfg_core_en 包边界采样〔②-8〕；i_vf_clr W1C ✅

## 2. 维度② 数据通路/算法维 —— 通过
- TUSER 48b 解码按 ICD §3：[0]SOP/[1]err/[3:2]SID/[39:4]PKT_LEN 36b/[47:40]AAD_LEN 8b；仅 SOP 拍采样 ✅
- 载荷 XOR：BEAT_FIFO（队头按 f_pay_mask 掩码逐字节）⊕ keystream 字节流（i_enc_blocks 按块序拆 64B/拍入 KS 缓冲），字节序与 M5 BUG-M5-A 修复后口径同构 ✅
- 载荷块数换算：ceil((PKT_LEN-AAD_LEN)/16) → o_pkt_payload_blocks（36b，含尾块）✅
- AAD 8b 计数收窄〔D-7〕；掩码基准 w_pkt_pos 逐拍 +64B ✅

## 3. 维度③ FSM/控制维 —— 通过
- 状态独热 11b：ST_CTL_IDLE→SOP→AAD→PAYLOAD→FLUSH→TAG/CMP→DONE + REJ/DROP/BYP 三分支，与微架构 §2 M6 状态名逐一对应 ✅
- default 分支回 IDLE；全态 rst_data_n 异步复位回 IDLE + i_soft_rst 同步清（C4）✅
- SOP 拍：控制字锁存（SID/PKT_LEN/AAD_LEN/bypass/旧钥 bank）+ 入口检查（REJ: >64KB/err=1/零载荷〔R-M6-3〕；DROP: E3/E5；BYP 判定）✅
- 控制字 2 组（当前包+已锁旧钥在途包）：w_old_bank 移交语义〔②-6〕，o_ctx_sw=bank/valid 变更 | 新旧 bank 不一致 ✅

## 4. 维度④ 错误落位维（E1~E6）—— 通过

| 错误 | 触发 | 落位 | 动作 |
|---|---|---|---|
| E1 len_overflow | 零载荷 REJ〔R-M6-3，E1 类〕+ M4 o_err_len_overflow 兜底转发 | **M6**（>64KB/err=1 入口首报在 M7〔分工〕，M6 ST_CTL_REJ 防御纵深不重复脉冲防双计〔D-13〕） | REJ 吞至 TLAST |
| E2 len_mismatch | TLAST 拍 i_blk_pkt_byte_cnt ≠ PKT_LEN | **M6** 脉冲 1 拍 | concl=0 → M7 ST_OUT_DISCARD |
| E3 aad_zero | SOP 拍 AAD_LEN=0 | **M6** 脉冲 1 拍 | DROP（concl=0，不产生 Tag〔TC-AAD-2〕） |
| E4 verify_fail | M5 比对失败（i_tag_match_valid && !match，DEC） | **M6** 脉冲 1 拍 + 粘滞（i_vf_clr W1C） | concl=0 整包丢弃，不出明文〔答 2.2〕 |
| E5 sid_invalid | SOP 拍 SID≥N（仅 N<4〔U-4 条件化〕） | **M6** 脉冲 1 拍 | DROP |
| E6 upstream_err | TUSER.err=1 | **M7** 首报（o_err_upstream）；M6 REJ 防御纵深不重复脉冲 | REJ 吞至 TLAST |

## 5. 维度⑤ 时钟/复位/CDC 维 —— 通过
- 纯 clk_data 200M 单域；全部输入（含 i_rk_bank_sel/i_cfg_*）均为 M9 同步后 clk_data 域落地信号；无组合跨域 ✅
- rst_data_n 异步断言+同步释放；i_soft_rst（C4 同步后）清 FSM/事件/缓冲指针 ✅

## 6. 维度⑥ 可综合性/风格维 —— 通过
- always_comb 全分支赋值（FSM next/掩码函数/调度许可）；always_ff 单驱动；无 latch ✅
- 状态常量 ST_ 前缀、常量大写、i_/o_/w_ 前缀、f_ 函数前缀（词典 v1.4）✅
- DBG_FSM_STATE=13b {i_gh_phase, 独热态}（ICD 0x48 预留）✅

## 7. 命名维（词典 v1.6）—— 通过（0 表外词根）
- 表内自查：sid/pkt/blk/aad/tag/err/len/cnt/sop/tlast/tuser/valid/ready/phase/bank/load/sel/desc/concl/byp/ctx/j0/ghash/ctr/sm4/gcm/pkt/start/last/wr/rd/num/lane/idx/addr/enc/dec/err/y/exp/mult/win/pp/red/fifo/buf/ram/ptr/axis/skid/load/sel ✅
- 新用词根核查：`infl`（在途计数）——缩写表外。**处置**：语义= in-flight，在 w_infl 内部信号使用；内部中间量词根允许描述性命名〔词典 §3 w_* 规则〕，不入端口不入文档接口面；登记候选 `infl` 待下轮词典追加（知会，无需返工）。
- `sched`/`slot`/`ks`/`bf`：同上内部量（scheduler/slot/keystream/beat-fifo 缩写），均不出端口；ks/bf 与词根 fifo/buf 语义相邻，自查标注。

## 8. 多流交错调度填充论证（D-12 / R-M6-1=A / P1~P3）
1. **II=3 根因**：M5 Y 递推 w_y_acc 回环 3 级（S1→S2→S3），同流相邻窗口发射间隔必须恰 3 拍（P2 硬契约；M5 侧只强制 ≥3，实测 MODE=3 违约复现取他流 Y' 错误——小豪会签）。
2. **stride-3 填充**：3 流固定相位槽（流 s 槽 s，s=0..2）轮转 A,B,C,A,B,C…：每流间隔恰 3，共享 w_y_acc 对齐（前窗 Y' 于 e+3 落入，后窗折叠恰取本流 Y'）；3 流即把 4 乘法器流水填满至 4 块/拍 ≈100Gbps 聚合（D-12 判据）。
3. **缺窗宁空勿填（P2）**：槽到而该流无窗口 → 该槽整段留空，不切他流（否则他流会取到错 Y'）；本模块调度 `w_sched_ok` 仅在「本流相位槽 ∧ i_gh_strm_ready[本流]」成立时发射，违例即空槽 ✅。
4. **第 4 流轮入**：仅当前三流 w_infl 全 0（整段空闲）时占用空槽（stride-3 轮转不破坏 3 流相位）；P3 包级残余空隙立项后扩展多包上下文（现状包级原子：w_infl≤1/流，换流不破坏包内原子性）。
5. **M5 流级对接（P1）**：i_gh_strm_ready[STREAM_NUM-1:0] ↔ M5 o_blk_ready_strm（每流 gap==0 发射许可），位宽/语义会签一致；M5 改造由小豪排队执行，若实现形态与本证明有出入由经理协调会签（D-15 指令）。
6. **聚合 100G 论证链**：单口 512b@200M=102.4Gbps ≥100G（小涛）→ 输入不瓶颈；GHASH 侧 3 流 stride-3 满填 = 4 块/拍 = 102.4G 聚合；单流峰值 ≈34Gbps（已知特性不作判据〔D-12〕）。

## 9. E_K(J0) 空闲槽调度（R-6①）—— 通过
- i_ctr_j0/i_ctr_j0_valid 捕获 → w_j0_pend 电平保持；**同拍数据优先**（w_m3_data=adv&&valid!=0 时 J0 顺延）；仅在无数据拍注入 M3（占用 lane0），注入拍撤销保持 ✅
- 回收 i_j0_enc/valid/sid → o_gh_j0_* 转发 M5（Tag 掩码项）✅；J0 与数据拍互斥，M3 契约「电平保持直至被注入」对齐 ✅

## 10. lint/编译实测（前置实测，非目检）—— 通过
| 项 | 口径 | 结果 | 证据 |
|---|---|---|---|
| vlogan（VCS O-2018.09-SP2，-sverilog -full64） | error=0 | ✅ EXIT=0，Error=0（唯一 Warning-[LINX_KRNL]=工具内核提示，与 M5 口径同） | sim/vlogan_m6/vlogan_m6.log |
| verilator lint（--lint-only -Wall） | UNDRIVEN=0/UNUSED=0/%Warning=0 | ✅ 全 0，EXIT=0 | sim/vlogan_m6/lint_gcm_ctl.log |
- 复测路径：`python scripts/remote_vlogan_check_m6.py`（上传+编译）、`python scripts/remote_lint_check_m6.py`（lint）。修复史：timescale 不一致（删，与全库一致）、w_sched_ok 声明并行、缺 endmodule、BF 数组深度、w_pay_left/w_bf_byp 未用、WIDTH 宽度 36 处→0。

## 11. 风险留观（2 项）
| ID | 项 | 说明 | 处置 |
|---|---|---|---|
| R-M6-6 | BF/KS 缓冲容量与包级原子余量 | BEAT_FIFO 64×~660b + KS 4KB 字节缓冲按 64KB 包 + 33 拍在途估算；实际最坏并发（DEC 迟到 Tag 叠加）需联调确认 | 集成联调核对，必要时加深 |
| R-M6-7 | i_gh_strm_ready 语义最终形态 | P1 会签=「gap==0 发射许可」；若小豪实现改为「窗口可接收+credit」，M6 w_sched_ok 组合逻辑需同步（改动≤5 行） | 等 M5 改造交付对表，出入由经理协调会签〔D-15〕 |

## 12. 边界确认（红线自查）
- 只写 M6：未动 M3/M4/M5/M7 任何文件 ✅；契约冻结项零改动 ✅；命名词典 v1.4 ✅；最小改动（新文件 gcm_ctl.sv + 两个检查脚本）✅

---

## 13. 交叉验证段（裁决人：小豪，2026-12-07，静态审查+接口对表，未改任何代码）

**裁决：PARTIAL**（功能链路存在疑似 P0 阻断项 + SOP 拍竞态，不可 CONFIRMED；无退化回归故非 REGRESSION）

### 13.1 P1 接口对表（o_blk_ready_strm ↔ i_gh_strm_ready）
- 位宽：M5 `o_blk_ready_strm[STREAM_NUM-1:0]` ↔ M6 `i_gh_strm_ready[STREAM_NUM-1:0]`，逐位一致（N=4）✅
- 语义：M5 `= (w_win_gap[s]==2'd0)`，发射后 gap=2→1→0 ⇒ 同流发射间隔 ≥3；M6 只在 `w_sched_ok`（=本流相位槽 ∧ strm_ready[本流]）取与，语义「gap==0 发射许可」与会签一致 ✅
- 结论：**P1 对表通过**；但 M5 的 ≥3 是安全网，「恰 3」由 M6 w_slot 相位保证（见 13.2）。

### 13.2 P2 调度硬契约审查 —— 部分符合
- 同流间隔：流 0..2 由 `w_slot==sid`（0,1,2 自由轮转）限定，连续发射恰 3 拍、缺窗留空不他流填入 ✅；流 3 分支不限相位槽，间隔由 M5 gap 兜底 =3 ✅
- **落差（问题 3）**：实现为**包原子**（单 FSM 单 w_cur_sid，一次一包），自审 §8.2/8.6「3 流填满 4 块/拍 ≈100G 聚合」的论证链在该形态下不成立（实际 GHASH 占用率 1 窗/3 拍 ≈ 1/3 填充，单流 ≈34Gbps）。§8.4 已自认包原子，但聚合论证仍以 D-12 判据下结论，属论证与实现口径不一致，需回经理/D-12 重新对表。

### 13.3 问题清单
1. **[疑似 P0] IDLE 死锁**：`o_blk_tready = i_res_tready && (w_gh_rdy || w_cur_byp)`，而 `w_sched_ok` 在 `w_state==ST_CTL_IDLE` 恒 0 ⇒ 复位后（w_cur_byp=0）IDLE 态 tready=0，SOP 拍永远无法 w_acc，FSM 无法离开 IDLE（仅上次包残留 bypass=1 时例外）。gcm_ctl.sv:556/601/616，静态推理，需小刘复核+仿真确认。
2. **[P1 功能] SOP 拍发射竞态**：SOP 拍的 `o_gh_blk_valid/o_gh_grant` 判定用旧包 `w_cur_byp/w_cur_drop`（锁存在下一拍生效，gcm_ctl.sv:499/617 vs 334-345）。旁路包后紧接 GCM 包 ⇒ SOP 拍（含 TUSER，M5 靠它切 ST）被 valid=0 丢弃，GHASH 整包错；反向亦然。BEAT_FIFO 掩码已用 `i_blk_sop?w_tu_*` 修正，唯发射路径漏改。
3. **[P2 论证]** 见 13.2 落差。
4. **[留观] ENC Tag 时序**：`o_res_valid` 只等 keystream（33 拍）不等 `w_tag_vld`，TLAST 拍弹出时 `o_res_tag` 理论可能未就绪。经验上 ks 延迟（33 拍）> GHASH 出 Tag 延迟，大概率安全，但无门控保证，联调核对（并入 R-M6-6）。
5. **[轻] 单拍包（SOP=TLAST）E2 校验被 `!i_blk_sop` 跳过**（gcm_ctl.sv:357），PKT_LEN 一致性对单拍包不设防。
6. **[轻] 文档版本滞后**：自审/RTL 注释标词典 v1.4，实际词典已 v1.5（strm/gap 已入表，`i_gh_strm_ready` 的 strm 词根合法）；`dbg`（o_dbg_fsm_state）未见入表，建议下轮追认。

### 13.4 E 落位一致性 —— 通过（附注）
- E2/E3/E5/verify_fail（脉冲+W1C 粘滞）均在 M6 落位，与分工一致 ✅；E1/E6 首报 M7，M6 对 >64KB/err=1 仅 REJ 防御不发脉冲、零载荷归 E1 类单发——无重复脉冲 ✅。附注：w_e4_r_next 仅在 `ST_CTL_CMP` 采比对事件，事件落 DONE 态会丢脉冲（match_vld 仍锁存，结论不受影响，留观）。

### 13.5 M7 描述符接口对表 —— 通过
- o_res_concl/tag/sid ↔ i_res_enc_concl/tag/sid（DEC 无 tag 口，DEC 实例 o_res_tag 输出 0 可悬空）；o_exp_tag_* ↔ o_exp_tag_dec_*（1/128/2+ready）；位宽/方向/TLAST 采样语义逐项一致 ✅。

### 13.6 R-M6-2 裁决建议（o_tag_* 三线）
- **保留**（ICD IF-4/IF-7 契约不变，删除即违约），但须消「双 Tag 源」隐患：建议 IF-4 对外 Tag 出口**唯一化**——由 M6 o_tag_valid/data/sid（每包 1 拍、sid 归属）直出，M7 i_res_enc_tag 路径仅作 Tag FIFO 内部缓存，禁止两路并联同一 ICV 出口；短期将 o_tag_* 与 i_res_enc_tag 引 ILA 对拍观测一致性，联调后定型（经理/接口评审终裁）。

### 13.7 FSM/命名维 —— 通过
- 独热 11b + ST_ 前缀 + default 回 IDLE + 异步复位/软复位清 ✅；除 13.3-6 版本标注外无表外词根违规。

> 处置建议：问题 1/2 交小刘修复（修复后本裁决人做 CONFIRMED_FIXED 复审），问题 3 回经理与 D-12 对表，4/5/6 留观入册。本段仅裁决未改代码。

## 15. 缺陷修复记录（DEF-2026-12-08-1，2026-12-08，小刘）
- 范围：DEF-A/B/C 共 5 处最小 diff（rtl/gcm_ctl/gcm_ctl.sv），逐条 diff+自证见
  doc/defect_DEF-2026-12-08-1_m6_gcm_ctl_sop_residual.md §5。
- DEF-A：ST_CTL_SOP 三分支按 w_br_last 单拍收口→DONE；o_blk_tready 增
  (!i_blk_sop || state==IDLE) 接纳门控（DONE→IDLE 回收后再接下一包）。
- DEF-B：f_pay_mask 第 4 参改 w_eff_byp || w_eff_drop || w_eff_rej。
- DEF-C：w_hold_load 补 && !w_eff_sopdrop；连带 ST_CTL_DROP TLAST 出口 FLUSH→DONE
  （drop 包不产生 Tag〔TC-AAD-2〕，TAG/CMP 无事件可等）。
- 双门复验：vlogan EXIT=0/Err=0（sim/vlogan_m6/vlogan_m6.log，2026-12-08 14:2x）；
  verilator lint --lint-only -Wall 全 0（sim/vlogan_m6/lint_gcm_ctl.log）。TB 零触碰，
  TC-M6-1~8 功能复验待小孙复跑（口径留痕："字节语义 plen 优先"——TC1/2=4 拍、TC4 AAD=192B）。
- 遗留观察（不在本缺陷单范围，未改，建议另立单）：w_aad_left 无递减（AAD>0 多拍包
  FSM 滞留 AAD、不进 PAYLOAD→无 keystream，现 TB 未覆盖）；SOP 拍 f_pay_mask 基址取
  w_pkt_pos 旧值（应为 0，影响多包流 SOP 拍掩码对齐）；REJ 首拍仍写 BF（framing 隐患）。

## 16. 缺陷修复记录（DEF-2026-12-08-2，2026-12-08，小豪）
- 范围：DEF-2 三项（①w_aad_left 无递减/转换条件错、②SOP 拍 f_pay_mask 基址旧值、
  ③REJ 首拍写 BF），rtl/gcm_ctl/gcm_ctl.sv 最小 diff 共 5 处；逐条 diff+复核结论见
  doc/defect_DEF-2026-12-08-2_m6_gcm_ctl_aad_seg_residual.md §1~§3。
- ①（P0，真缺陷）：:364-367 新增按拍递减（64B/拍、饱和归零）；:379-381 SOP 装载含
  SOP 拍消耗（w_aad_left 语义=本拍消耗后剩余 AAD 字节）；:271-273 转换条件
  w_aad_left=='0（迟一拍）→ w_aad_left<=127（下一拍必含载荷字节即转 PAYLOAD）。
- ②（P1，真缺陷）：:726-728 f_pay_mask 基址 SOP 拍（state=IDLE）取 0，不再用
  上包残留 w_pkt_pos（包间不回 0，第二包起 SOP 拍掩码错位）。
- ③（P2，真缺陷）：:721-723 BF 写入判定 w_state!=ST_CTL_REJ（SOP 拍恒真漏判）→
  !w_eff_rej（本拍生效量，与 DEF-B 同口径）；REJ 包首拍不写 BF，消孤儿拍 framing 隐患。
- 双门复验（2026-12-08 复跑）：vlogan EXIT=0/Error=0（sim/vlogan_m6/vlogan_m6.log）；
  verilator lint EXIT=0 UNDRIVEN/UNUSED/WARN=0（sim/vlogan_m6/lint_gcm_ctl.log）。
- DEF-1（5 处 diff）零回退：修复前后 diff 仅含上述 DEF-2 五处；DEF-1 现场
  :261-263（w_br_last 收口）/:601（SOP 接纳门控）/:731（掩码第 4 参 w_eff_*）/
  :645（hold_load !w_eff_sopdrop）/ST_CTL_DROP 出口 DONE 原样未动。
- 遗留（新观察，未在本单修，见缺陷单 §5）：混合段界拍/SOP 拍的 CTR advance 时序缺口
  （alen<128 包 keystream 块缺口 <=128B、单拍正常包 0 advance）——需 M4/M6 推进节奏
  解耦，超最小 diff 范围；小孙 AAD 多拍用例若检查 res 数据会暴露，建议 alen>=128 先行。
- 备注：本文件尾部曾混入 4881B 异常二进制块（主机加密代理写入异常，非 RTL 范围），
  已清除并复核 §1~§15 文本零丢失。

## 17. 缺陷修复记录（DEF-2026-12-08-4，2026-12-08，小刘；复审：小豪）

- 缺陷：零气泡（back-to-back）拍流下第 2 拍可在 ST_CTL_SOP 译码拍被收（:601 门控仅挡
  SOP 拍）——(a) 2 拍包 TLAST 被吞 FSM 堵死；(b) REJ 多拍包第 2 拍写 BF+入 GHASH 孤儿拍。
- 修复（最小 diff，1 行加法 0 删除）：:601 o_blk_tready 表达式追加 (w_state != ST_CTL_SOP)
  ——SOP 译码拍不收任何拍，零气泡第 2 拍由 M7 保持至 FSM 进入 AAD/PAYLOAD/REJ 后正常消费。
- 零气泡语义推演（详见缺陷单 §3）：2 拍包 TLAST→次拍正常收口 FLUSH 不再滞留 ✅；REJ 多拍包
  第 2 拍在 REJ 态收（w_eff_rej=1）不写 BF/不入 GHASH ✅；单拍包背靠背/有气泡/REJ 恒收语义
  均不变 ✅；ST_CTL_SOP 单拍无条件跳出（:261-266 不依赖 w_acc），tready 仅多反压 ≤1 拍，
  无死锁/活锁。
- 双门复验绿（sim/vlogan_m6/）：vlogan EXIT=0 Error=0（vlogan_m6.log）；verilator lint
  EXIT=0 UNDRIVEN/UNUSED/%Warning 全 0（lint_gcm_ctl.log）。
- 既有 8 处修复零回退：git diff 仅含 1 行加法，DEF-1 五处（:261-263/:601 原文保留/:731/
  DEF-A/DEF-C）与 DEF-2 三处（:367-369/:726-728/:723）均在 diff 外，零触碰。
- TB 零触碰；零气泡拍内用例由小孙并行补入复验（本记录随其结果更新）。

## 18. 缺陷修复记录修正（DEF-2026-12-08-4 定位修正，2026-12-08，小刘）

- 实测（小孙零气泡基线 def4_fail_baseline.md）修正 §17 预判：GHASH/FSM 侧全对（gh=4/
  gh_tlast=2/fsm=001），断点在 **res 写出侧 keystream 推进域**——o_ctr_blk_adv/o_enc_blk_valid
  仅 PAYLOAD 态发射，零气泡 alen=64 包的载荷拍落 AAD 态被收→0 推进→0 keystream→w_head_ok
  恒 0→BF 队头永卡（res=1/res_tlast=0）。
- 修复（最小 diff）：新增 w_beat_pay（含载荷字节拍=f_pay_mask 同口径），o_ctr_blk_adv/
  o_enc_blk_valid 改按 w_beat_pay 发射（原 ST_CTL_PAYLOAD 限定删除）；:601 SOP 译码拍
  不收拍（round-1）保留为纵深防御。
- 零气泡推演：TC-11 res=4/2、TC-12 res=2/1、TC-13 res=4/2 各达成；混合段拍供需前缀恒等式
  （每载荷拍推进 64B≥need≤64B）成立，keystream 欠推消除（兼收 DEF-3 根因）。
- 双门绿：vlogan EXIT=0 Error=0；verilator lint EXIT=0 UNDRIVEN/UNUSED/WARN 全 0
  （sim/vlogan_m6/）。8 处既有修复 diff 外零触碰；TC-M6-9 adv_cnt==3 判据语义不变。
- DEF-3 复核：res 停等症状误报（TC-M6-10 res=3/3 反证），根因并入本单收口，建议关单；
  TB payload XOR 比对缺口移交小孙。

## 19. 缺陷修复记录（DEF-2026-12-08-5 三症状并入〔D-2026-12-08-12〕，2026-12-08，小刘）

- 范围：keystream 收口/推进域，仅 rtl/gcm_ctl/gcm_ctl.sv 6 处最小 diff（M4/M3/TB 零改动）。
  三症状：①多包流 KS 错位（w_beat_pay 电平停顿拍重复发射同一 CTR 组，b4 消费 b3 组）；
  ②混合段 k=32..63 KS 缺失（adv 落 M4 J0 态被丢，组生成缺 4 块域）；③ADV-SOP 同拍契约
  违例（SOP 含载荷拍 adv/last 与 pkt_start 同拍落 IDLE 被丢，单拍包 M4 滞留 RUN）。
- 修复：adv/last 推迟 2 拍恒落 RUN 态（w_beat_pay 判据=DEF-4 口径保留）+ 发射与推迟 adv
  同拍脉冲 + KS cnt 消费入账 + tlast 收口同拍 push 归零基址跟随写入址。逐条 diff+三症状
  推演见 doc/defect_DEF-2026-12-08-5_m6_gcm_ctl_ks_domain_residual.md §2~§4。
- 修正记账：此前"混合段根因已由 DEF-4 收口"结论被 TC-10 实测证伪，如实修正（DEF-4 只收
  推进判据、未收发射时序）。
- 双门：vlogan EXIT=0 Error=0；verilator lint EXIT=0 UNDRIVEN/UNUSED/WARN=0
  （sim/vlogan_m6/）。12 处既有修复零回退：DEF-1 5 处+DEF-2 5 处 diff 外零触碰（12 点位
  文本抽查 TOTAL_MISS=0），DEF-4 2 处判据保留、:548/:555 为同口径时序收口（延伸非回退）。
- 待复验（小孙，判据零改动）：TC-M6-9/10 XOR 转零 + ③参数域（1≤alen<64/单拍包）观测点。
