# M1 `sm4_gcm_top` RTL 自审清单（2026-12-07，小刘）

> 依据：doc/icd_draft_v0.1.md v0.5（IF-1~IF-10、§2/§3/§5/§7）；doc/decision_log.md D-2026-12-04-6（双工方案 A）、D-2026-12-07-18（R-M6-2）+ **D-2026-12-07-22①（Tag 口源改 M7 Tag FIFO 出口回归 U-3，M6 o_tag_* 转 ILA 对拍观测）**、D-2026-12-07-20/21（C6 对接 M10、遗留③ perf 生产者→M1 接线/无口出提案）；doc/microarch_v0.3.md §2 M1；naming_dictionary v1.8。
> 交付：rtl/sm4_gcm_top/sm4_gcm_top.sv（一文件一模块，纯结构集成+复位派生+集成胶合，无状态机）。**只写 M1，子模块内部零触碰，ICD 冻结接口零偏离。**

## 1. 交付与双门实测（sim/vlogan_m1/，脚本 scripts/remote_vlogan_check_m1.py）

| 门 | 命令 | 判据 | 实测 | 结论 |
|---|---|---|---|---|
| vlogan 编译 | `vlogan -full64 -sverilog -timescale=1ns/1ps -work lib_rtl -l vlogan_m1/vlogan_m1.log`（pkg+M2~M10+M1 共 11 文件） | VLOGAN_EXIT=0 且 Error=0 | VLOGAN_EXIT=0、Error=0（vlogan_m1.log） | ✅ |
| verilator lint | `verilator --lint-only -sv -Wall --top-module sm4_gcm_top -I../rtl ...`（lint_m1.log） | UNDRIVEN=0 且 UNUSED=0 | UNDRIVEN=0、UNUSED=0 | ✅ |
| lint 其余告警 | 同上 | 记录归因 | PINCONNECTEMPTY×17（ILA 预留口显式悬空，§6；D-22 改线后 Tag 6 口转实接，23→17）、VARHIDDEN×2（M6 gcm_ctl 参数遮蔽 pkg，M6 既有，子模块零触碰不改）、UNOPTFLAT×1（M6 w_gh_fire↔M5 o_blk_ready 跨模块组合路径，verilator 平坦分析误报嫌疑，M5/M6 单模块 lint 均绿） | 非门禁项，报小涛/接口评审 |

## 2. ICD IF-1~IF-10 逐接口核对表（顶层端口=ICD 信号表逐字命名/位宽/方向）

| IF | 端口组 | 位宽/协议 | 落点 | 核对 |
|---|---|---|---|---|
| IF-1 | i_s_axis_enc_tdata/tkeep/tstrb/tuser/tlast/tvalid + o_s_axis_enc_tready | 512/64/64/48/1/1/1 | M7 i_s_axis_enc_*（直通） | ✅ 逐信号一致 |
| IF-2 | i_s_axis_dec_* + o_s_axis_dec_tready | 同上 | M7 i_s_axis_dec_* | ✅ |
| IF-3 | o_m_axis_enc_tdata/tkeep/tstrb/tuser/tlast/tvalid + i_m_axis_enc_tready | 同上 | M7 o_m_axis_enc_*（双向存转包尾交付） | ✅ |
| IF-4 | o_tag_enc_valid/data/sid + i_tag_enc_ready | 1/128/2/1，valid+ready+data〔U-3〕 | **源=M7 Tag FIFO 出口（u_axis_if.o_tag_enc_* 直驱），U-3 反压链完整〔D-22〕**；M6(ENC) o_tag_* 转 ILA 三源对拍观测（§G1，R-M6-2 保留） | ✅ 端口契约一致；ready 反压链完整（§2.1 ready 链路行） |
| IF-5 | o_m_axis_dec_* + i_m_axis_dec_tready | 同 IF-3 | M7 o_m_axis_dec_* | ✅ |
| IF-6 | o_verify_fail | 1b 高有效脉冲（粘滞=ERR_FLAG[3] W1C〔§5 统一约定〕） | = M10 o_err_pulse[3]（E4 合并脉冲，M6(DEC) o_verify_fail 源） | ✅ |
| IF-7 | i_tag_dec_valid/data/sid + o_tag_dec_ready | 1/128/2/1〔U-2/U-3〕 | M7 Tag 入口（期望 Tag FIFO→M6(DEC) 比对） | ✅ |
| IF-8 | s_axi_aw/w/b/ar/r 全组 | ADDR=12b DATA=32b〔答 3.3〕 | M8 gcm_regs 直通（clk_cfg） | ✅ |
| IF-9 | i_clk_data / i_clk_cfg | 200M / 100M，异步 | 数据/配置域划分；CDC 全在 M9（含 M10 C6 口〔D-20〕），M1 无绕过 M9 的跨域线 | ✅ |
| IF-10 | i_rst_n + 软复位 | 异步低有效、同步释放〔答 3.4〕 | §A 复位树：硬复位各域 2FF 同步释放；软复位 M9 同步释放后组合（M9 只接硬复位，防软复位自锁） | ✅ |
| §5 | o_err_len_overflow/o_err_len_mismatch/o_err_aad_zero/o_err_sid_invalid/o_err_any | 高有效单拍脉冲 | M10 合并脉冲 bit[0/1/2/4] + o_err_any（E7）；E6 输入侧无输出口〔D-17〕 | ✅ |

### 2.1 Tag 口 ready 反压链路核对（U-3〔D-22〕）

| Tag 口 | valid/data 方向 | ready 链路 | 反压回 M7 FIFO | 核对 |
|---|---|---|---|---|
| IF-4 ENC Tag 出口 | u_axis_if.o_tag_enc_valid/data/sid（M7 Tag FIFO 出队口）→ 顶层 o_tag_enc_* | i_tag_enc_ready → u_axis_if.i_tag_enc_ready → Tag FIFO 出队门控（cnt!=0 且 ready 才弹出） | ✅ 反压作用于 M7 Tag ENC FIFO 出队，FIFO 满则上游 res 缓存入端停（w_rd_enc_gate_ok），不吞数据 | ✅ 链路完整 |
| IF-7 DEC Tag 入口 | 顶层 i_tag_dec_* → u_axis_if.i_tag_dec_*（M7 Tag DEC FIFO 入队口） | o_tag_dec_ready ← u_axis_if.o_tag_dec_ready（cnt!=DEPTH 不满即收） | ✅ 反压作用于 M7 Tag DEC FIFO 入队，满则外部 producer 停，valid/data 保持不吞 | ✅ 链路完整 |

> 说明〔D-22〕：IF-4 源改 M7 Tag FIFO 出口后，valid+ready 同源于同一 FIFO 出队握手（U-3「反压不得吞数据」由 FIFO 出队语义天然满足）；M6 o_tag_* 无 ready 口不再位于功能通路，转 ILA 三源对拍观测（§G1 stub），R-M6-2 对拍验证价值保留。

## 3. M2~M10 实例化清单（9/9 模块齐，13 实例）

| # | 模块 | 实例 | 数量 | 双工归属 |
|---|---|---|---|---|
| M2 | sm4_key_exp | u_key_exp | 1 | 全核共享（rk 装载广播双 M3、bank_sel/rk_valid 广播、H 写广播双 M5、i_ctx_idle=双 M6 与） |
| M3 | sm4_enc_core | u_enc_core_enc / u_enc_core_dec | 2 | 每方向 1（4 块/拍） |
| M4 | gcm_ctr | u_ctr_enc / u_ctr_dec | 2 | 每方向 1（IV 初值 M9 广播，每流单寄存器口径〔ICD §7.2〕） |
| M5 | ghash_core | u_ghash_enc / u_ghash_dec | 2 | 每方向 1 |
| M6 | gcm_ctl | u_ctl_enc(DIR_DEC=0) / u_ctl_dec(DIR_DEC=1) | 2 | 每方向 1 |
| M7 | gcm_axis_if | u_axis_if | 1 | 双工 1 实例（S/M_AXIS 双向+双 Tag 口+双存转） |
| M8 | gcm_regs | u_regs | 1 | cfg 共享 |
| M9 | gcm_cfg_cdc | u_cfg_cdc | 1 | 全核唯一 CDC 落点 |
| M10 | gcm_err_obs | u_err_obs | 1 | 共享（两方向错误分线 i_err_pulse_enc/dec，位序 E1..E6〔M8 口径〕） |

## 4. 时钟/复位/CDC 核对

- clk_data：M2~M7/M10 data 侧 + §D 胶合；clk_cfg：M8/M9 cfg 侧/M10 C6 接收侧（M10 双域口已按设计跨域，属其内部契约）。
- 跨域连线清单：仅 M8↔M9↔M10 的 C1~C8 通道（全在 M9 内部同步）；M1 层**无**跨域直连（含胶合：全部 data 域取数）。
- 复位树：i_rst_n→w_rst_hard_{data,cfg}_n（2FF 同步释放）；rst_data_n=w_rst_hard_data_n & M9.o_rst_data_soft_n；rst_cfg_n 同构。M9 的 i_rst_*_n 接**硬复位**（若接组合复位，C4 软复位会把 M9 内部释放同步链自锁=死锁，已按 M9 自审「与硬复位组合」语义接线）。软复位范围=全核（M2~M8/M10 均经 rst_*_n 覆盖，M6/M7 另有 i_soft_rst 功能清）。

## 5. 集成接线提案（P-1~P-4；**不擅改子模块**，报经理/接口评审）

| # | 缺口 | M1 处置 | 后续建议 |
|---|---|---|---|
| P-1 | M7 无 o_perf_byte_enc/dec（D-21 遗留③） | M1 派生：M_AXIS 已交付拍 tkeep popcount（8b，0=无事件），语义=「M_AXIS 字节增量」与 M10/M8 口径一致 | M7 补输出口后删除 §D1 胶合 |
| P-2 | M5 无 o_tag_sid/o_match_sid | M6 i_gh_tag_sid/i_tag_match_sid ← M6 o_pkt_sid 回环（M6 单包串行，Tag/比对脉冲均在本包 FSM 内，SID 精确） | M5 补 sid 输出口后直连 |
| P-3 | M8 无 ERR_FLAG W1C 清零输出 | M6 i_vf_clr=0（M6 粘滞镜像仅复位/软复位清；ICD 粘滞载体 ERR_FLAG[3] W1C 由 M8 内部实现，验收判据不受影响） | M8 补 o_vf_clr（或裁决删除 M6 冗余粘滞） |
| P-4 | M9 i_busy/i_enc_active/i_dec_active/i_ctx_busy/i_cur_iv_low/i_dbg_last_sid/i_dbg_last_len/i_dbg_fsm_state 无生产者口 | §D 胶合派生：active/busy←o_ctx_idle；ctx_busy←key_wr/rk_load 电平；cur_iv_low←IV 重载回执保持；dbg_last←res TLAST(concl=1) 提升（ICD 语义=最近完成包）；fsm_state 13b→8b={phase,idx,2'b0}（0x48 编码未冻结） | 各源模块补状态输出口；ICD 0x48 编码会签 |
| — | M7 E1/E6 口未分方向 | 双向 OR 注入两方向分线（M10 同拍合并 1 脉冲〔D-13〕不重复计数） | 联调核对归 R-M6-6 |

## 6. ILA 对拍点 stub（D-18 预留；本版不例化 ILA 核，23 个观测口显式悬空待挂探针）

1. **Tag 三源对拍（D-18/R-M6-2 主对拍点，D-22 后 M6 直出退出功能通路转观测）**：w_ila_tag_m6e_*=M6 o_tag_*（直出，原 IF-4 源） vs M7 i_res_enc_tag（缓存入端） vs o_tag_enc_*（缓存出口=IF-4 对外出口）——观测同一 ICV 两路径一致性，联调后接口评审终裁；三源事件已挂 cover（§G1，仿真侧消费观测网，lint UNUSED=0）；
2. M5 o_y_acc×2、M3 o_blk_valid×2：数据通路观测；
3. M6 o_verify_fail_sticky×2/o_ctx_sw×2/o_tag_exp_sid×2/o_dbg_fsm_state(dec)、M6(ENC).o_exp_tag_ready、M6(DEC).o_res_tag：控制/状态观测；
4. M10 o_dbg_err_flag/o_dbg_cnt_freeze/o_dbg_snap_valid/o_dbg_snap_cnt（M10 自审 §7 清单）+ o_cnt_data 总线挂接点；
5. M7 o_tag_enc_valid/data/sid：缓存出口对拍。

## 7. 参数化清单（②-14，顶层 parameter 透传）

DATA_W=512（ICD 冻结；子模块取 pkg 同源）｜STREAM_NUM=4→M2/M3/M4/M6｜RK_NUM=32（SM4 级数固定）→M2/M3｜ENC_LAT=33（流水延迟）→M6｜缓冲深度：BEAT_FIFO_DEPTH=8/KS_FIFO_DEPTH=16→M6；SKID_DEPTH=2/IN_FIFO_DEPTH=8/BUF_AW=10/DESC_DEPTH=16/TAG_FIFO_DEPTH_ENC=4/TAG_FIFO_DEPTH_DEC=8→M7｜MAX_PKT_BYTES=65536〔D-8〕→M6｜CNT_NUM=8→M9/M10。GHASH 乘法流水级数（2~3 可参数化）M5 无参数口——留微架构后续项，不在 M1 层加戏。

## 8. 六维 + 命名维自审

| 维 | 结论 | 说明 |
|---|---|---|
| 接口 | ✅ 通过 | §2 IF-1~IF-10+§5 逐信号核对全对；Tag 口 valid+ready+data〔U-2/U-3〕；双工方案 A 双独立端口组〔D-6〕 |
| 位宽 | ✅ 通过 | 512/64/48/128/36/2/96/128/32/12 逐口核对；4*BLK_W=512 拍通路；STREAM_NUM*4/STREAM_NUM*KEY_W/STREAM_NUM*IV_W/CNT_NUM*CNT32_W 汇聚口与子模块同式 |
| 复位 | ✅ 通过 | §4 复位树；异步断言+各域同步释放；软复位全核；M9 接硬复位防自锁（RDC 说明 §4） |
| CDC | ✅ 通过 | M1 无跨域直连；全跨域收敛 M9（C1~C8）；无绕过 M9 连线（微架构 M1 检查项） |
| 可综合性 | ✅ 通过 | 无状态机/无 initial/无延迟；胶合仅组合+同步 FF；generate 定宽；vlogan Error=0 |
| 可测性 | ✅ 通过 | §6 ILA 对拍/观测预留 23 口+探针清单；错误/计数/状态均有回读通路（M8 DBG/ERR/计数器） |
| 命名维（v1.8） | ✅ 通过 | i_/o_/w_ 前缀、clk_{域}/rst_{域}_n、_n 低有效、_q 成组寄存器、大写 localparam；词根 enc/dec/ctrl/ctl/gh/ks/rk/sm4/ctr/res/concl/tag/exp/match/sid/pkt/start/last/len/blk/adv/valid/ready/tuser/tkeep/tstrb/tdata/tlast/soft/busy/active/ctx/cur/iv/low/dbg/fsm/state/perf/byte/pulse/err/any/cnt/freeze/snap/mask/trig/key/wr/ack/load/sel/bank/h/j0/y/byp/mode/core/en/init/hold/fail/flag/add 均在表内或 v1.2~v1.8 追认用法；**补录建议（知会不阻塞）**：`ila`/`hard`（w_rst_hard_*）/`idx`（f_fsm_idx）/`ks`（w_{dir}_ks_*，M6 KS_FIFO 既有用法）建议下轮词典批量追认 |

## 9. 风险与未决项

1. **[已关闭 D-22①] IF-4 ready 反压链路**：裁决 Tag 口源改 M7 Tag FIFO 出口——valid+ready 同源 FIFO 出队握手，U-3「反压不得吞数据」天然满足；ready 链路见 §2.1。M6 o_tag_* 转 ILA 三源对拍观测（§G1），R-M6-2 对拍验证价值保留（替代原「备选改型待评审」，R-M6-6 相关项随关闭）。
2. **[P2] P-1~P-4 接线提案**（§5）待经理裁定/子模块补口后回收胶合。
3. **[P2] M7 E1/E6 双向注入**口径需联调核对（不重复计数已论证，实测待小孙 TC-OBS 激励）。
4. ~~**[P3] lint 非门禁告警**：VARHIDDEN×2/UNOPTFLAT×1 均在 M5/M6 子模块（零触碰不改），报小涛/接口评审归档。~~ **已清零（2026-12-08，D-2026-12-08-7）**，见 §10。
5. **[P3] DBG_FSM_STATE 8b 编码**为 M1 提案映射，ICD 0x48 编码未冻结，需 ICD 终签包会签。

## 10. lint 清零记录（2026-12-08，D-2026-12-08-7/8）

全量回归预热实测 sm4_gcm_top lint WARN=18（明细 log 20 条：PINCONNECTEMPTY×17+VARHIDDEN×2+UNOPTFLAT×1），③-10「0 告警」门禁 FAIL。处置：

| 类别 | 条数 | 处置 | 改动 |
|------|------|------|------|
| VARHIDDEN（gcm_ctl 参数遮蔽 pkg） | 2 | 修复清零 | gcm_ctl.sv：`import sm4_gcm_pkg::*` 改显式导入列表（排除 STREAM_NUM/MAX_PKT_BYTES），参数语义不变 |
| UNOPTFLAT（w_gh_fire 假环） | 1 | 修复清零 | ghash_core.sv：w_beat_use 拆独立 always_comb；结构确认=o_blk_ready 不依赖 i_blk_adv，合并块误判环，逻辑不变 |
| PINCONNECTEMPTY（ILA 预留观测口） | 17 | 豁免入表 | sm4_gcm_top.sv：4 组 `/* verilator lint_off/lint_on PINCONNECTEMPTY */` 注释对（ILA stub 保留〔R-M6-2〕）；逐条豁免表 doc/lint_waiver_D-2026-12-08-7.md |

复跑（scripts/remote_vlogan_check_m1.py，10.10.30.100）：verilator lint %Warning=0（0 未豁免告警）、UNDRIVEN=0、UNUSED=0、VERILATOR_EXIT=0；vlogan VLOGAN_EXIT=0、Error=0。M1 无功能改动（仅 lint 相关注释/import/块拆分），DEF-4 w_beat_pay 修复无触碰。
