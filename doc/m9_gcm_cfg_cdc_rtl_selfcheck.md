# M9 `gcm_cfg_cdc` RTL 自审清单（六维 + 命名维 v1.6，PROJECT_RULES §5.2）+ C1~C8 约束对应表

> 模块：rtl/gcm_cfg_cdc/gcm_cfg_cdc.sv（M9，一文件一模块）；pkg 零改动（CNT_NUM 为模块参数）。
> 依据：③-7 裁决（D-2026-12-07-1）五类同步结构；microarch_v0.3 §2 M9/§5 C1~C8；m8_gcm_regs_rtl_selfcheck.md §1（接口对齐基准）；icd_draft_v0.1.md v0.5 §5/§7〔②-5〕；constr/sm4_gcm_top.xdc C1~C8（D-2026-12-07-3 已签）；naming_dictionary v1.6。
> 结论标记：**通过** / 不通过（六维+命名维**无不通过项**）。

## 0. lint/编译实测（前置证据，2026-12-07 服务器 10.10.30.100，脚本 scripts/remote_vlogan_check_m9.py）

| 项 | 命令 | 结果 |
|---|---|---|
| vlogan 编译 | `vlogan -full64 -sverilog -timescale=1ns/1ps -work lib_rtl ../rtl/sm4_gcm_pkg.sv ../rtl/gcm_cfg_cdc/gcm_cfg_cdc.sv`（sim/vlogan_m9/vlogan_m9.log） | VLOGAN_EXIT=0，**Error=0**，Warning=1（仅 LNX_OS_VERUN 平台告警，与 RTL 无关） |
| verilator lint | `verilator --lint-only -sv -Wall --top-module gcm_cfg_cdc -I../rtl ...`（sim/vlogan_m9/lint_m9.log） | VERILATOR_EXIT=0，**UNDRIVEN=0、UNUSED=0、%Warning=0** |

> 编译失败 1 次（首轮漏声明 i_key_ack 端口，Error-[IND]）→ 补端口后复测双绿（失败 1 次即修复，未触 2 次停线阈值）。

## 1. 五类同步结构 + C1~C8 约束对应表（③-7 逐类落地，结构↔XDC 一一对应）

| XDC | 跨域信号 | ③-7 策略类 | RTL 实现结构（模块内位置） | 约束口径（XDC 已签模板） |
|---|---|---|---|---|
| C1 | 密钥 128b×4 流（cfg→M2 装载口） | 多比特握手 | req/ack 4 相握手（ST_HS_IDLE→REQ→SYNC→ACK→IDLE）+ 数据保持寄存器 w_key_*_hold_q（req~ack 期稳定）；多流低编号优先仲裁串行化送 M2 单装载口；§3.1 | req/ack false_path（双 FF 首级）；128b 数据总线 set_max_delay 2.5ns -datapath_only |
| C2 | IV 初值 96b×4 流（cfg→M4 装载口） | 多比特握手 | 同 C1 通道结构（独立通道，未与 C1 合并帧——合并帧为【设计提案待评审】，不擅用）；§3.2 | 同 C1（96b 数据总线） |
| C3 | MODE/CORE_EN 单比特 | 双 FF | data 侧 2 级 FF（ASYNC_REG 属性防优化），包边界采样生效〔②-8〕由 M6 裁决；§2 | 双 FF 首级 false_path |
| C4 | 软复位 SOFT_RST | 异步断言+同步释放 | cfg 脉冲展宽 w_soft_act → 两域复位同步器（异步断言 w_arst_*_n、释放沿双 FF）→ o_rst_cfg_soft_n/o_rst_data_soft_n/o_soft_rst；§1 | 复位同步器输出 false_path -to 各寄存器；恢复/移除按 UG903 |
| C5 | STATUS/DBG_* 回读 | 双 FF+影子 | data 侧影子寄存器 w_shd_stat_q 同拍捕获全字段（同拍一致）→ 影子→cfg 双 FF（65b 捆绑总线，ASYNC_REG）；§4 | 双 FF 首级 false_path |
| C6 | 计数器组 32b×8 | 握手快照 | cfg 触发（上沿一次事务）→ req/ack 握手 → data 侧单拍原子捕获 i_cnt_data（o_cnt_freeze 指示）→ 数据保持 w_snap_hold_q 回 cfg；§5 | 快照 req/ack false_path；快照数据 set_max_delay -datapath_only |
| C7 | 事件脉冲 E1~E6/包计数/PERF（data→cfg） | 状态回读类扩展（脉冲不直接跨域） | data 侧事件累积为增量（饱和计数，防单拍丢失）→ 增量帧握手（数据保持，结构同 C1）→ cfg 侧按增量逐拍还原脉冲（M8 +1/拍、PERF +增量/拍，总账精确）；§6 | 同 C5 归类（帧数据按 C1 数据总线口径） |
| C8 | 换钥/包边界事件回执（data→cfg） | 状态回读类 | 域内状态（i_ctx_busy/i_cur_iv_low）入 C5 影子寄存器后经 C5 双 FF 路径回读（不另设脉冲通道，照落点表）；§4 | 同 C5（无独立例外） |
| 表外 | ERR_MASK 6b（cfg→data） | 控制多比特=握手（C1 结构类） | 变化触发握手帧 §3.3；C1~C8 表未列该信号，归类与约束按 C1 数据总线模板【出入报经理】 | 同 C1 数据总线模板 |

## 2. 维度①：接口维 —— **通过**

- cfg 侧全部信号名/位宽逐一对齐 M8 §1 提案接口（gcm_regs 端口一一镜像，方向互换）：o_ctrl_mode/o_ctrl_core_en/o_soft_rst_req/o_err_mask/o_snap_trig/o_key_valid/o_key_data/o_iv_init_valid/o_iv_init ↔ 本模块 i_*；本模块 o_busy/o_enc_active/o_dec_active/o_ctx_busy/o_cur_iv_low/o_dbg_*/o_*_inc/o_err_pulse/o_perf_byte_add ↔ M8 i_*。
- data 侧对齐消费模块既有端口：o_key_sid/o_key_data/o_key_wr/i_key_ack = M2 i_key_sid/i_key_data/i_key_wr/o_key_ack（电平保持至 ack〔T-L1〕）；o_iv_sid/o_iv_init/o_iv_wr = M4 i_iv_sid/i_iv_init/i_iv_wr（单拍写脉冲）；o_soft_rst = M6 i_soft_rst（同步后高有效）。
- **T-L1~T-L7 对齐**：o_key_wr 电平保持至 i_key_ack〔T-L1 源端模式对偶〕；一帧=一流一钥，M2 内部 32 字批装载/COMMIT〔T-L2/T-L7〕不在本模块；o_key_sid/o_key_data 装载期稳定〔数据保持〕；换钥包边界生效〔②-6 / D-14 A 时延语义〕由 M2 bank 翻转保证，M9 只做配置传递〔T-L3~T-L5 边界外〕；复位后 req/ack 归位、无在途悬空〔T-L6〕。
- 触发语义契约【提案，报经理】：i_key_valid/i_iv_init_valid/i_snap_trig 为电平，每次断言（上升沿）触发一次事务；多流同拍置位按低编号优先串行化。

## 3. 维度②：位宽维 —— **通过**

- KEY_W=128/IV_W=96/SID_W=2/STREAM_NUM=4/CNT32_W=32 全取 pkg 冻结参数；CNT_NUM=8 为模块参数（默认 8，对应 8 个 32b 回绕计数器〔②-5〕）。
- C7 增量帧 80b=enc16+dec16+perf24+err(6×4b)；饱和加防回绕污染；cfg 还原 perf 每拍 ≤255B（M8 i_perf_byte_add 8b 口径一致）。
- C5 影子总线 65b（3+STREAM_NUM+STREAM_NUM×4+SID_W+32+8），切片偏移 localparam 显式计算，逐字段与 M8 位宽核对一致（CTX_STATUS[7:4]=4b/流、DBG_LAST_LEN 32b、DBG_FSM_STATE 8b）。

## 4. 维度③：复位维 —— **通过**

- **软复位同步释放时序说明（C4）**：i_soft_rst_req 单拍脉冲〔M8 自清零〕→ cfg 域展宽 w_soft_act（8 拍=80ns，保证两域均见断言）→ w_soft_act 经 `w_arst_*_n = rst_*_n & ~w_soft_act` **异步断言**两域复位同步器（对 clk_data 无固定相位=异步断言〔③-7 C4〕）→ 释放沿经双 FF 同步（释放后 2 拍输出翻高，**同步释放**〔②-12〕）→ o_rst_cfg_soft_n/o_rst_data_soft_n 交 M1 与硬复位组合、o_soft_rst（data 域同步后高有效）交 M6。
- 释放顺序语义：数据域清流水后 STATUS.BUSY=0 由 M6 保证（C4 落点，M9 不裁决）；R3.4 在途数据不出现在输出由 M6/M7 落地。
- 各通道 FSM/同步器/增量计数全部以 w_arst_*_n 异步复位，复位值 0；软复位全核〔②-12〕保证握手两侧同复位归位（req/ack 同清零，在途握手不悬空、不误触发）。
- rst_cfg_n/rst_data_n 异步低有效、同步释放由 M1 提供（本模块只消费）。

## 5. 维度④：CDC 维 —— **通过**（本模块即 CDC 实现）

- 五类结构齐备（§1 表）；异步输入全部 ≥2 级同步（规则 §4.2/4.4）：所有 *_meta_q/_sync_q 双 FF 链带 `ASYNC_REG="TRUE"`（防综合优化，微架构 M9 清单项）；跨域多比特全部走握手+数据保持或影子+双 FF，无组合逻辑跨域、无裸单拍脉冲跨域（C7 脉冲→增量→帧→还原，杜绝采样丢失/亚稳）。
- 每条跨域路径可被 report_cdc 归类：req/ack 逐通道成对、无组合环；数据保持总线在保持期稳定（XDC set_max_delay -datapath_only 结构前提成立）。
- **握手快照读值精确一致说明（C6，TC-OBS-1 偏差=0）**：①捕获原子性——全部计数器在同一 clk_data 沿锁存进 w_snap_hold_q（同拍冻结快照，无撕裂）；②传输稳定性——hold 寄存器自 req 断言至 ack 完成不变（数据保持+握手，无亚稳采样/位间错位）；③回读=冻结值——o_snap_cnt 在 cfg 侧锁存的是捕获拍冻结值；捕获后计数器立即继续计数（o_cnt_freeze 仅 1 拍捕获指示，事件不丢）。故读值=触发时刻精确计数值，偏差=0。
- C7 增量还原总账精确：data 侧每事件 +1（PERF +增量）入待传增量（饱和保护）→ 帧转移（增量全量入账）→ cfg 侧逐拍还原直至清零，M8 计数总和=事件总数（前提：增量计数器不饱和，见 §8 风险）。

## 6. 维度⑤：可综合性维 —— **通过**（附 lint 实测）

- 全部 always_ff/always_comb/assign/generate，可综合子集；**无原语**〔②-13〕、无延迟/系统任务〔规则 §4.9〕；always_comb 全分支赋值（仲裁/饱和逻辑默认赋值，无 latch）；case 带 default、非法态回 ST_HS_IDLE〔规则 §4.3〕；同一 always 块只描述一个时钟域〔§4.6〕。
- lint 实测（§0）：UNDRIVEN=0、UNUSED=0、%Warning=0；复位同步器/双 FF 用 ASYNC_REG 属性写法（可综合、保留寄存器）。
- 资源预估：FF ≈ 保持寄存器（130+98+6+80+256）+ 同步链（~150）+ FSM/增量计数（~200）≈ 900~1k FF；LUT ≈ 仲裁+饱和+还原 ≈ 300~500；无 RAM/DSP。clk_cfg 100M/clk_data 200M 时序无风险（纯寄存器+小组合）。

## 7. 维度⑥：命名维（对照 naming_dictionary.md v1.6）—— **通过**（附词典补录建议）

- 前缀 i_/o_/w_、clk_{域}/rst_{域}_n、ST_ 状态常量、_n 低有效、大写 localparam、_q 成组寄存器后缀（v1.6 已入表）全符合；词根复用既有用法（cfg/cdc/key/iv/init/req/ack/valid/ready/wr/rd/sid/ctx/err/cnt/dbg/snap〔M8 追认〕/mask〔M8〕/trig〔M8〕/hold/soft〔M8〕/busy〔M8〕/perf〔M8〕/byte〔M8〕/mode〔M8〕/core〔M8〕/en〔M8〕/load/sel/bank/commit/pkt/enc/dec/last/len/fsm）；同对象同写法（key_data 与 M8/M2 一致、iv_init 与 M4 一致），无单字母/无语义缩写/风格混杂。
- 词典补录建议（不返工，供词典维护裁决）：`sync` = 同步器（synchronizer）；`meta` = 亚稳级（metastability，双 FF 首级）；`shadow` = 影子寄存器（本模块 w_shd_ 缩写 shd 一并入表）；`fsm` = 状态机；`hold` = 保持；`drain` = 还原/排空；`pend` = 待传累积；`arst` = 异步复位；`sat` = 饱和；`freeze` = 冻结。

## 8. 出入报经理项 / 风险与遗留

| # | 项 | 说明 | 去向 |
|---|---|---|---|
| 1 | **C6 快照回读口无 M8 对应输入**（o_snap_cnt/o_snap_valid 256b）：M8 §1 提案接口的计数器为 cfg 域脉冲计数（C7 还原），快照总线暂无消费方 | 与 M8 §1「按其接口对齐、出入报经理」条款：M9 已对齐 §1 全部信号；快照口为 C6 结构必备落点（对 M10/后续寄存器读一致性扩展预留） | 经理裁决：M10 对接或登记接口扩展 |
| 2 | **ERR_MASK 6b 为 C1~C8 表外信号**：按 ③-7「控制多比特=握手」归 C1 结构类实现（变化触发握手帧），约束按 C1 数据总线模板 | 落点表 C3 仅列单比特控制，ERR_MASK 未列 | 经理/小涛：落点表与 XDC 增补归类行 |
| 3 | **C7 增量饱和风险**：极端事件率（持续 >1 事件/clk_data 拍且帧往返未完成）下待传增量计数器饱和会丢计数。缓解：增量计数 16/24b 饱和（正常包速率余量 ≥10^4 倍）、单帧全量转移 | TC-OBS-1 激励速率下偏差=0；64B 线速小包极限（~200M 事件/s）超出 cfg 域 100M 还原速率属接口口径问题（M8 冻结为脉冲计数） | 小孙 TC-OBS-1 覆盖；经理知会极限口径 |
| 4 | 触发语义契约（电平上沿=一次事务、重触发需撤销）为 M9↔M8 提案约定 | M8 §1 未定义边沿/电平语义 | 经理裁决（可落 ICD 勘误） |
| 5 | TB（tb_unit_gcm_cfg_cdc）：握手时序/软复位/快照偏差=0/增量还原用例 | 按边界不写验证环境 | 小孙/小宇验证计划 |
| 6 | 词典补录 10 词（§7） | — | 词典维护流程（经理） |

## 9. 六维+命名维结论：**全部通过**（无「不通过」项）
