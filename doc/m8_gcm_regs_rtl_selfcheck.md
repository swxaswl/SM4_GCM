# M8 `gcm_regs` RTL 自审清单（六维 + 命名维 v1.5，PROJECT_RULES §5.2）与 ICD §7 逐寄存器核对表

> 模块：rtl/gcm_regs/gcm_regs.sv（M8，一文件一模块）；pkg 增补：rtl/sm4_gcm_pkg.sv（仅补 CTX_OFF_KEY_W1..W3 三个地址常量，既有内容零改动）。
> 依据：doc/icd_draft_v0.1.md §7（v0.5，签字冻结 D-2026-12-07-1 A，AXI-Lite 32b/12b 随签）；§5（E1~E6、单错误端口合并计数〔D-2026-12-07-13〕）；decision_log ②-5/②-6/②-8/②-22/①-1；naming_dictionary v1.5。
> 结论标记：**通过** / 不通过（本次六维+命名维**无不通过项**）。

## 0. lint/编译实测（前置证据，2026-12-07 服务器 10.10.30.100，脚本 scripts/remote_vlogan_check_m8.py）

| 项 | 命令 | 结果 |
|---|---|---|
| vlogan 编译 | `vlogan -full64 -sverilog -timescale=1ns/1ps -work lib_rtl ../rtl/sm4_gcm_pkg.sv ../rtl/gcm_regs/gcm_regs.sv`（sim/vlogan_m8/vlogan_m8.log） | VLOGAN_EXIT=0，**Error=0**，Warning=1（仅 LNX_OS_VERUN 平台告警，与 RTL 无关） |
| verilator lint | `verilator --lint-only -sv -Wall --top-module gcm_regs -I../rtl ...`（sim/vlogan_m8/lint_m8.log） | VERILATOR_EXIT=0，**UNDRIVEN=0、UNUSED=0、%Warning=0** |

> 〔lessons_learned 2026-12-07-2〕lint 实测前置已执行，UNDRIVEN/UNUSED 双零——M4 DEF-2026-12-07-1 类漏检（端口无驱动）在本模块不存在（输出侧带 g_ctx_out generate 全组显式驱动核对）。

## 1. 维度①：接口维 —— **通过**

- S_AXI_LITE 5 通道信号与 ICD IF-8 一致：DATA=32b、ADDR=12b〔D-2026-12-07-1 随签〕；bresp/rresp=OKAY(2'b00)。
- 状态机 `ST_LITE_IDLE → ST_LITE_WR / ST_LITE_RD → ST_LITE_RESP → ST_LITE_IDLE`（微架构 M8 命名），单 outstanding；AW/W 可任意先后到达（半部先到进 ST_LITE_WR 补齐）；同拍 AW+W 齐备直接提交。
- **valid 不依赖 ready**〔规则 §4.5〕：bvalid 仅由状态机置位、rvalid 在 ST_LITE_RD 登记后恒输出，与 bready/rready 无关；awready/wready/arready 纯组合于状态与半部标志，不回压依赖任何 valid（arready 对 awvalid/wvalid 的观察为**仲裁选择**（写优先、单 outstanding），非 ready 依赖 valid 的握手反压——AXI-Lite 允许 slave 侧仲裁）。
- 对内侧带（cfg 域）：o_ctrl_mode/o_ctrl_core_en/o_soft_rst_req/o_err_mask/o_snap_trig + 密钥/IV 装载侧带（o_key_valid/o_key_data/o_iv_init_valid/o_iv_init）+ 计数/状态事件输入口，与 M9 接口点一致（M9 在制，位宽已按 pkg 冻结参数）。

## 2. 维度②：位宽维 —— **通过**

- ADDR=12b（CFG_ADDR_W）、DATA=32b（CFG_DATA_W）均取 pkg 冻结常量；KEY_W=128（4×32b）、IV_W=96（3×32b）、SID_W=2、STREAM_NUM=4〔②-22〕全经 pkg。
- 计数器 8 个全部 `logic [31:0]`，`+32'd1` 自然回绕（见 §7 行为说明）；PERF 增量口 i_perf_byte_add=8b（单拍 ≤255B 增量），零扩展 24'h0 相加无截断。
- CTX_STATUS[7:4] 取 `i_cur_iv_low[n*4 +: 4]` 精确 4b；DBG_LAST_LEN 32b（PKT_LEN 36b 低 32b 口径〔ICD §7〕）。
- 读多路全 32b 对齐拼接，逐路核对无位错位（见 §8 核对表）。

## 3. 维度③：复位维 —— **通过**

- rst_cfg_n 异步低有效、同步释放（释放点 M1/M9〔②-12/③-7〕）；`always_ff @(posedge clk_cfg or negedge rst_cfg_n)` 与 M2/M4/M7 基线一致。
- 复位值逐项对 §7：CTRL=0（MODE=GCM、CORE_EN=0）、ERR_FLAG=0、ERR_MASK=0、8 计数器=0、DBG_SNAP_TRIG=0、CTX_CTRL=0、KEY/IV=0；VERSION 为常量不受复位影响。STATUS/CTX_STATUS/DBG_LAST_*/DBG_FSM_STATE 为直通观测无寄存器，复位值不适用（ICD「—」）。
- SOFT_RST 自清零〔②-12〕：写 1 仅产生 o_soft_rst_req 单拍脉冲，寄存器位读回 0；软复位「全核、同步释放」语义由 M9/M1 落地，M8 只发请求（边界内）。

## 4. 维度④：CDC 维 —— **通过**

- M8 全部逻辑位于 clk_cfg 100MHz 单时钟域，模块内**无跨域**；所有 data 域来的状态/计数/错误事件输入（i_busy、i_err_pulse、i_*_inc、i_dbg_*）经 M9 同步后进入（微架构 C2/C5：影子+双 FF 同步落点 M9/M10），M8 不做同步器（红线：CDC 结构在 M9）。
- 装载侧带 o_key_*/o_iv_init_* 为 cfg 域电平/数据，跨域握手移交 M9〔③-7 C2〕。输出 CDC/RDC 约束需求：ERR_FLAG/计数器回读链路 false path（双 FF 首级）随约束清单送小涛，M8 不出约束文件。

## 5. 维度⑤：可综合性维 —— **通过**（附 lint 实测）

- 全部 always_ff/always_comb/assign/generate，可综合子集；**无原语**（红线）；地址译码（always_comb 读多路 w_rdata_mux、写提交 case）**默认赋 32'h0 全覆盖，无 latch**。
- lint 实测（§0）UNDRIVEN=0/UNUSED=0/%Warning=0；`f_strb_merge` 为 automatic function（词根 `f_`〔v1.4〕），静态可综合。
- 每流 KEY/IV 为 2 维 packed 寄存器阵列 `w_key_w_q[STREAM_NUM][4]`/`w_iv_w_q[STREAM_NUM][3]`，推断为 FF（128b×4+96b×4=896b FF，资源预估约 224 FF+AXI 逻辑，远低于预算；100MHz 配置域时序无风险）。

## 6. 维度⑥：命名维（对照 naming_dictionary.md v1.5）—— **通过**（附词典勘误建议）

- 词根全部入表：gcm/reg/cfg/cnt/err/ctx/dbg/sid/key/iv/init/wr/rd/addr/valid/ready/req/ack/pkt/enc/dec/tag/len/strm(v1.5)/ovf/sop 等；前缀 i_/o_/w_/clk_/rst_、ST_ 状态常量、_n 低有效、大写 localparam 全符合。
- 信号名逐项核对：s_axi_*（总线标准命名，ICD 原名）、o_key_valid/o_iv_init_valid（valid 全拼）、w_err_w1c、w_wr_commit、i_perf_byte_add 等无杜撰缩写。
- 词典勘误建议（不返工，供词典维护裁决）：① `_q` 后缀词典标注「暂不使用」，但 M6 gcm_ctl 已用（w_bank_q/w_vld_q）且本模块寄存器输出成组使用 `_q`——建议词典该行改「可选、成组使用（M6/M8 已用）」；② `w1c`（write-1-clear）、`byp` 已入表（byp 在表），`w1c` 建议补录（M8 用 w_err_w1c，语义为 ERR_FLAG 清零方式，ICD 原词 W1C）。

## 7. 行为说明（验收标准要求项）

### 7.1 ERR_FLAG W1C 粘滞行为
- 置位：i_err_pulse[5:0]（E1~E6 合并单脉冲口〔D-2026-12-07-13〕）任一拍置对应位；粘滞保持。
- 清零：对 0x00C 写数据位=1 清对应位（仅 STRB[0] 生效），写 0 无效果；读回当前粘滞值。
- **同拍冲突裁决**：置位优先于 W1C 清零（`(flag & ~w1c) | pulse`），新错误不丢；已置位被同拍 W1C 清+新脉冲同来时该位保持 1（脉冲不重复计数——计数器与置位同源同拍 +1，一次事件计一次）。

### 7.2 计数器 32b 回绕行为〔②-5〕
- 8 计数器（ENC/DEC_PKT、TAG_FAIL〔①-1〕、ERR_OVF/MIS/AAD0/SID、PERF_BYTE）一律 `+1`（PERF 为 +i_perf_byte_add）模 2^32 自然回绕，无饱和、无溢出中断、无软件清零口（ICD 未定义清零，RO）；回绕语义：0xFFFF_FFFF+1→0x0000_0000，软件需差值法读取（100G 下 PERF 约 0.34s 回绕一次〔ICD R-3〕已知风险，属口径裁决不改）。

### 7.3 保留地址行为〔ICD §7.3 / 微架构 M8〕
- 全局区空洞（0x014~0x01C、0x050~0x0FF）、流上下文 +0x24~+0x3C、0x200~0xFFF：**写忽略**（无任何寄存器更新、无副作用）、**读 0**；bresp/rresp 恒 OKAY（不报 DECERR/SLVERR，ICD 未要求错误响应，冻结件零偏离）。
- RO 寄存器写忽略（VERSION/STATUS/ERR_FLAG 除外的 RO 项/计数器/CTX_STATUS/DBG_LAST_*）；WSTRB 按字节生效于 RW 寄存器（KEY/IV/CTRL/ERR_MASK/CTX_CTRL/DBG_SNAP_TRIG），W1C 与控制位仅 STRB[0]。

### 7.4 控制位生效时机（边界声明）
- CTRL.MODE 旁路〔②-8〕：M8 **只出寄存器值**，包边界生效时机由 M6/M1 裁决（M8 不做门控）；CORE_EN 同。
- 密钥/IV 装载侧带：CTX_CTRL.KEY_VALID/IV_RELOAD 置 1 时对应 o_key_valid/o_iv_init_valid 有效、数据为该流 KEY/IV 寄存器当前值；**换钥包边界生效、在途包按旧钥**〔②-6/DEF-2026-12-07-3 A 时延语义〕由 M2/M6 侧 bank 机制保证，M8 只供数不裁决。

## 8. 与 ICD §7 逐寄存器核对表（v0.5 冻结件）

| 地址 | 名 | 访问 | 复位 | ICD 定义 | RTL 实现 | 核对 |
|---|---|---|---|---|---|---|
| 0x000 | VERSION | RO | 版本编码 | 版本编码 | 32'h0001_0000（自定：主1.次0，标注于文件头） | ✅ |
| 0x004 | CTRL | RW | 0 | [0]MODE [1]SOFT_RST 自清零 [2]CORE_EN | 逐位实现；[1] 读 0、写 1 发单拍脉冲 | ✅ |
| 0x008 | STATUS | RO | — | [0]BUSY [1]ENC_ACTIVE [2]DEC_ACTIVE | i_busy/i_enc_active/i_dec_active 直通 | ✅ |
| 0x00C | ERR_FLAG | W1C | 0 | [0]LEN_OVF..[5]UPSTREAM_ERR（E1~E6） | 6b 粘滞+W1C，位序与 §5 E1..E6 对齐 | ✅ |
| 0x010 | ERR_MASK | RW | 0 | 错误屏蔽（对应 ERR_FLAG 位序） | 6b RW，o_err_mask 输出 | ✅ |
| 0x020 | ENC_PKT_CNT | RO | 0 | 加密完成包计数 32b 回绕 | i_enc_pkt_inc +1 回绕 | ✅ |
| 0x024 | DEC_PKT_CNT | RO | 0 | 解密完成包计数 | i_dec_pkt_inc +1 回绕 | ✅ |
| 0x028 | TAG_FAIL_CNT | RO | 0 | Tag 失败计数〔①-1〕 | i_err_pulse[3](E4) +1 回绕 | ✅ |
| 0x02C | ERR_OVF_CNT | RO | 0 | 超限包计数 | i_err_pulse[0](E1) +1 回绕 | ✅ |
| 0x030 | ERR_MIS_CNT | RO | 0 | 包长/TLAST 不一致计数 | i_err_pulse[1](E2) +1 回绕 | ✅ |
| 0x034 | ERR_AAD0_CNT | RO | 0 | 0 字节 AAD 拒收计数 | i_err_pulse[2](E3) +1 回绕 | ✅ |
| 0x038 | ERR_SID_CNT | RO | 0 | 流 ID 越界计数 | i_err_pulse[4](E5) +1 回绕 | ✅ |
| 0x03C | PERF_BYTE_CNT | RO | 0 | M_AXIS 线路字节数〔②-16〕 | +i_perf_byte_add 回绕 | ✅ |
| 0x040 | DBG_LAST_SID | RO | — | 最近完成包流 ID | i_dbg_last_sid 低 2b 零扩展 | ✅ |
| 0x044 | DBG_LAST_LEN | RO | — | 最近包长低 32b | i_dbg_last_len 直通 | ✅ |
| 0x048 | DBG_FSM_STATE | RO | — | gcm_ctl 状态机编码 | i_dbg_fsm_state 8b 零扩展 | ✅ |
| 0x04C | DBG_SNAP_TRIG | RW | 0 | 计数器快照触发 | 1b RW，o_snap_trig 输出 | ✅ |
| 0x100+n×0x40 +0x00..+0x0C | KEYn_W0..W3 | RW | 0 | 密钥 128b，包边界生效〔②-6〕 | 4×32b×4 流，WSTRB 字节写 | ✅ |
| +0x10..+0x18 | IV_INITn_W0..W2 | RW | 0 | IV 初值 96b | 3×32b×4 流 | ✅ |
| +0x1C | CTX_CTRL | RW | 0 | [0]KEY_VALID [1]IV_RELOAD | 逐位；置 1 驱动装载侧带 valid | ✅ |
| +0x20 | CTX_STATUS | RO | — | [0]CTX_BUSY [7:4]CUR_IV_LOW | i_ctx_busy[n]、i_cur_iv_low[n*4 +: 4] | ✅ |
| +0x24..+0x3C | 保留 | — | — | 写忽略/读 0 | 同（default 分支） | ✅ |

> 注（E6 计数口径）：§5 表中 E6 计数器名 ERR_UP_CNT **无对应冻结地址**（§7 冻结映射 0x020~0x03C 不含该寄存器）；冻结件零偏离红线优先，本实现 E6 仅置 ERR_FLAG[5]、不计数（与派工单任务项 3 计数器清单一致：包计数/Tag 失败/性能字节）。若需 E6 计数须走变更登记新增寄存器——已列遗留项移交经理。

## 9. 遗留/移交项（非本模块职责）

| # | 项 | 去向 |
|---|---|---|
| 1 | §5 E6 计数器 ERR_UP_CNT 无冻结地址（本实现不计数，见 §8 注） | 经理裁决：变更登记新增或勘误 §5（知会用户） |
| 2 | M8→M9 侧带/回读信号名与位宽（本实现为提案接口） | M9 编码时按本文件 §1 对齐，出入报经理 |
| 3 | ERR_FLAG/计数器回读链路 CDC 约束（false path 双 FF 首级） | 约束需求清单送小涛签核 |
| 4 | 词典勘误 `_q`/`w1c`（§6） | 词典维护流程（经理） |
| 5 | TB（tb_unit_gcm_regs）：AXI-Lite 握手/W1C 同拍/回绕/保留地址用例 | 小孙/小宇验证计划（本模块不写 TB） |
