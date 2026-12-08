# M10 `gcm_err_obs` RTL 自审清单（2026-12-07，小刘）

> 依据：doc/icd_draft_v0.1.md v0.5 §5（E1~E6 命名/极性【AI 提案】按其实现）/§7（32b 回绕〔②-5〕、E6 仅标志不计数〔D-2026-12-07-17〕）；doc/microarch_v0.3.md §2 M10/§5 C6/C7；doc/decision_log.md D-2026-12-07-13（E1~E6 两方向同拍合并 1 脉冲）、D-2026-12-07-20（C6 快照回读口对接 M10）；doc/m9_gcm_cfg_cdc_rtl_selfcheck.md §1（C6 对接基准）；doc/m8_gcm_regs_rtl_selfcheck.md §1（i_err_pulse[5:0] 位序=E1..E6）；naming_dictionary v1.7。
> 交付：rtl/gcm_err_obs/gcm_err_obs.sv（一文件一模块）。**只写 M10，冻结契约零触碰。**

## 0. lint/编译实测（前置证据，2026-12-07 服务器 10.10.30.100，脚本 scripts/remote_vlogan_check_m10.py）

| 门 | 命令（服务器 10.10.30.100，cd $BASE/sim） | 结果 |
|---|---|---|
| vlogan 编译 | `vlogan -full64 -sverilog -timescale=1ns/1ps -work lib_rtl ../rtl/sm4_gcm_pkg.sv ../rtl/gcm_err_obs/gcm_err_obs.sv`（sim/vlogan_m10/vlogan_m10.log） | VLOGAN_EXIT=0，**Error=0**，Warning=1（仅 LNX_OS_VERUN 平台告警，与 RTL 无关） |
| verilator lint | `verilator --lint-only -sv -Wall --top-module gcm_err_obs -I../rtl ...`（sim/vlogan_m10/lint_m10.log） | VERILATOR_EXIT=0，**UNDRIVEN=0、UNUSED=0、%Warning=0** |

**双门绿**（判据：VLOGAN_EXIT=0 且 Error=0；UNDRIVEN=0 且 UNUSED=0〔lessons_learned 2026-12-07-2〕）。日志已回捞落本地 sim/vlogan_m10/。

## 1. 维度①：接口维 + C6 对接逐信号核对表 —— **通过**

- 错误输入位序 = E1..E6 = bit[0..5]，对齐 M8 i_err_pulse 提案接口；两方向输入 i_err_pulse_enc/i_err_pulse_dec 由 M1 集成按 E1~E6 分线接入（M6 o_err_len_mismatch/o_err_aad_zero/o_verify_fail/o_err_sid_invalid、M7 o_err_len_overflow/o_err_upstream）。
- 输出 o_err_pulse/o_enc_pkt_inc/o_dec_pkt_inc/o_perf_byte_add/o_cnt_data 与 M9 i_* **同名同宽**；i_err_mask/i_cnt_freeze/i_snap_cnt/i_snap_valid 与 M9 o_* 同名同宽。

### C6 对接逐信号核对表（D-2026-12-07-20：o_snap_cnt/o_snap_valid 观测语义归属 M10）

| M9 信号（gcm_cfg_cdc.sv 行号） | 方向（对 M10） | 宽度 | M10 信号 | 位序/语义核对 |
|---|---|---|---|---|
| i_cnt_data（L102） | M10→M9 | CNT_NUM×32b=256b | o_cnt_data | ✅ 位序 [0]=ENC_PKT [1]=DEC_PKT [2]=TAG_FAIL [3]=ERR_OVF [4]=ERR_MIS [5]=ERR_AAD0 [6]=ERR_SID [7]=PERF，与 M9 参数注释（L38）及 ICD §7 地址序 0x020~0x03C 一致；用 CNT_IDX_* 常量索引装配 |
| o_cnt_freeze（L87） | M9→M10 | 1b，1 拍 | i_cnt_freeze | ✅ 仅观测（→o_dbg_cnt_freeze）；M9 捕获 i_cnt_data 自身完成，M10 计数器不停拍（事件不丢，与 M9 §1 行为说明③一致） |
| o_snap_cnt（L70） | M9→M10 | 256b | i_snap_cnt | ✅ cfg 域接收，i_snap_valid 时锁存进 o_dbg_snap_cnt 保持至下次快照（只读观测，不回写） |
| o_snap_valid（L71） | M9→M10 | 1b，1 拍 | i_snap_valid | ✅ 1 拍有效语义一致（→o_dbg_snap_valid） |
| i_err_pulse（L100） | M10→M9 | 6b | o_err_pulse | ✅ 位序 E1..E6；合并单脉冲口径〔D-13〕由本模块产生 |
| i_enc_pkt_inc/i_dec_pkt_inc（L98/99） | M10→M9 | 1b×2 | o_enc_pkt_inc/o_dec_pkt_inc | ✅ 同名同宽（寄存转发，事件不丢） |
| i_perf_byte_add（L101） | M10→M9 | 8b | o_perf_byte_add | ✅ 同名同宽；两方向同拍和 ≤128B（64B/拍/方向〔512b 通路〕）<255，饱和 255 仅防御 |
| o_err_mask（L81） | M9→M10 | 6b | i_err_mask | ✅ 仅屏蔽 E7 聚合（ERR_MASK=错误中断/聚合屏蔽〔ICD §7.1〕，不影响计数/ERR_FLAG 置位）——语义解释列入 ICD 终签清单 |

## 2. 维度②：位宽维 —— **通过**

- 计数器一律 `logic [CNT32_W-1:0]`（CNT32_W=32，pkg 冻结）+32'd1 自然回绕〔②-5〕：0xFFFF_FFFF+1→0x0000_0000，无饱和、无清零口（RO 语义，与 M8 计数器行为说明一致）。
- i_perf_byte_enc/dec 8b+8b → w_perf_sum 9b（防截断）→ 归一 8b；w_perf_byte_cnt_q + {24'd0, w_perf_add_q} 零扩展相加无截断（同 M8 口径）。
- o_cnt_data/i_snap_cnt = CNT_NUM*CNT32_W = 256b（CNT_NUM=8 默认参数，对齐 gcm_cfg_cdc 同名参数）。

## 3. 维度③：复位维 —— **通过**

- 计数器复位=0、粘滞位复位清〔微架构 M10 检查清单〕；clk_data 侧 always_ff 异步复位 rst_data_n，clk_cfg 侧 rst_cfg_n（异步低有效、释放同步由 M1 复位树/C4 保证）。
- 软复位经 M1 并入 rst_*_n（C4），本模块无独立软复位口、不重复实现；M10 全部状态随复位归零，无复位恢复弧 FSM（纯计数器/寄存器〔微架构 M10 检查清单第 5 项〕）。

## 4. 维度④：CDC 维 —— **通过**（本模块无新增跨域路径）

- 事件/合并/计数全在 clk_data 域内（E1~E6 合并计数为 C7 域内逻辑〔验证计划 §5 CDC 复核〕，不改 C1~C8 落点）；i_snap_cnt/i_snap_valid 为 M9 C6 已完成同步的 cfg 域回读口，M10 内部仅 cfg 域寄存接收。
- 结论：**零新增跨时钟域/复位域路径**，无新增约束需求（C5/C6/C7 约束仍由 M9 侧承载，constr 不改）。
- CDC/RDC 结构说明：无同步器需求（唯一跨域数据已在 M9 完成握手快照）；复位域=clk_data/rst_data_n、clk_cfg/rst_cfg_n 两组，各自异步复位，无跨复位域信号。

## 5. 维度⑤：可综合性维 —— **通过**（附 lint 实测）

- 纯 always_ff/always_comb/assign，无 initial/延时/不可综合结构；计数器+复位寄存器综合为 FF+加法器（8×32b FF ≈256 FF + 7 个 32b 增量加法器，PERF 增量加法 32b；预估 LUT <300、FF ~330、DSP=0、BRAM=0——供小涛复核）。
- lint 实测（§0）：UNDRIVEN=0、UNUSED=0、%Warning=0；无 ASYNC_REG 需求（无同步器）。
- 可测性：计数器组/粘滞/快照均有输出口可见（o_cnt_data/o_dbg_*），ILA 预留见 §7；计数器无清零口（RO 口径）但可观测、可经复位受控。

## 6. 维度⑥：命名维（对照 naming_dictionary.md v1.7）—— **通过**（附补录建议）

- 前缀 i_/o_/w_/clk_{域}/rst_{域}_n、大写 localparam、_q 成组寄存器后缀（v1.6 入表）全符合；无单字母信号（E1_BIT/CNT_IDX_* 为常量非信号）。
- 词根复用既有用法（err/pulse/enc/dec/pkt/cnt/dbg/snap/freeze/mask/perf/byte/flag/add/any/trig/soft〔v1.7 追认〕/ovf/tag/sid/aad/init 等）；同对象同写法：i_err_pulse 位序注释与 M8 一致、o_snap_cnt/i_snap_cnt 与 M9 一致、o_perf_byte_add 与 M8 i_perf_byte_add 一致、CNT32_W 复用 pkg。
- **补录入表建议（知会，不阻塞）**：`pulse`/`dbg`/`flag`/`fail`/`any`/`add`/`merge` 为 M8/M9/ICD 已接纳写法（同对象同写法〔总则 2〕）但词根表无独立行，建议下轮词典修订批量追认（与 M8/M9 自审遗留同性质，不返工既有模块）。

## 7. ILA 预留信号清单（观测点，命名按词典 v1.7）

| # | 信号 | 域 | 类别 | 观测语义 |
|---|---|---|---|---|
| 1 | o_dbg_err_flag[5:0] | clk_data | 状态 | E1~E6 粘滞镜像（复位清；软件 W1C 落 M8 ERR_FLAG） |
| 2 | o_cnt_data[255:0]（M10→M9 总线，ILA 探针挂接） | clk_data | 计数 | 8 计数器实时值（位序同 C6 组） |
| 3 | o_dbg_snap_cnt[255:0] | clk_cfg | 计数 | C6 快照保持值（读一致性=触发时刻精确计数） |
| 4 | o_dbg_cnt_freeze | clk_data | 关键握手 | C6 捕获指示（1 拍，对齐快照锁存拍） |
| 5 | o_dbg_snap_valid | clk_cfg | 关键握手 | C6 回读有效（1 拍） |
| 6 | o_err_pulse[5:0] / o_err_any（输出口挂探针） | clk_data | 关键事件 | 合并错误脉冲 / E7 聚合（中断挂接点） |
| 7 | i_cnt_freeze / i_snap_valid（输入口挂探针） | data/cfg | 关键握手 | 快照握手两端对时 |

> 备注：ERR_FLAG（0x00C）为 M8 寄存器（W1C），微架构 §5 C5 落点 M6/M10→M9→M8——本模块提供粘滞镜像源（o_dbg_err_flag）与合并脉冲源（o_err_pulse→M9 C7→M8 i_err_pulse 置位），不实现 W1C（M8 职责）。

## 8. 行为口径核对（红线项）

- **E1/E6 同拍合并 1 脉冲〔D-13〕**：两方向按位 OR（w_err_merge），同拍同错误类合并 1 脉冲、计数少 1；同拍不同错误类各自成立（含 AAD>255B 时 E1+E6 双重报错〔R-5〕：E1 计数 +1、E6 仅置标志）。
- **E6 仅标志不计数〔D-2026-12-07-17〕**：w_err_pulse_q[E6_BIT] 置 w_err_flag_q[5]（→M8 ERR_FLAG[5]），不产生计数增量、无 ERR_UP_CNT；需计数走变更登记。
- **32b 回绕〔②-5〕**：8 计数器 +1 自然回绕；PERF 字节口径〔②-16〕= M_AXIS 线路字节（两方向同拍和并入单计数器，R-3 回绕风险沿用 ICD 已知项）。

## 9. ICD 终签清单（M10 实现所依据的【AI 提案】项，报经理汇总送签）

| # | 项 | 本实现取值 | 依据 |
|---|---|---|---|
| 1 | §5 E1~E6 端口命名与极性【AI 提案】 | o_err_len_overflow/o_err_len_mismatch/o_err_aad_zero/o_verify_fail/o_err_sid_invalid/i_err_upstream，高有效单拍脉冲（M10 输入侧按 bit[0..5] 接） | ICD §5 表，按提案实现 |
| 2 | E7 o_err_any【AI 提案】 | 合并脉冲经 ERR_MASK 屏蔽后按位或，高有效单拍 | ICD §5 E7 行 |
| 3 | ERR_MASK 语义解释（中断/聚合屏蔽，不影响计数/ERR_FLAG 置位） | 仅屏蔽 o_err_any | ICD §7.1 措辞解释，建议终签明确 |
| 4 | i_err_pulse 位序 = E1..E6 = bit[0..5] | 同 M8 提案接口 | m8 自审 §1 |
| 5 | C6 快照回读口消费语义（保持至下次快照、只读） | o_dbg_snap_cnt/o_dbg_snap_valid | D-2026-12-07-20 |

## 10. 风险与未决项（报经理/知会）

| # | 项 | 说明 | 处置 |
|---|---|---|---|
| 1 | 微架构 §2 M10 文本列「ERR_UP 计数、debug 计数」与冻结件冲突 | D-2026-12-07-17 裁决 E6 仅标志不计数（§7 冻结件无 ERR_UP_CNT）；「debug 计数」无冻结地址 | 本实现按 D-17 + §7 冻结 8 计数器执行；微架构文本勘误归文档维护（晓意），debug 观测走 ILA 预留/DBG 寄存器（M8 0x040~0x04C） |
| 2 | 计数双源口径 | M10 data 域计数（C6 快照源）与 M8 cfg 域计数（C7 还原脉冲）并存；极端事件率下 C7 增量饱和会使 M8 读值与 M10 快照值偏差 | 已知特性档案（D-2026-12-07-20 第 3 条）；精确读数以 C6 快照口径为准，TC-OBS-1 激励速率下偏差=0 |
| 3 | i_perf_byte_enc/dec 生产者未定 | M7 暂无 perf 输出口（M1 集成时接线）；单源生产者可只接一侧、另一侧接 0 | 集成时核对；两方向同拍和 ≤128B<255 无截断 |
| 4 | 词根表 pulse/dbg/flag/fail/any/add/merge 补录 | §6 建议项 | 下轮词典修订追认（不返工） |
| 5 | ERR_MASK 仅屏蔽 E7 的解释为提案 | 见 §9 #3 | 终签确认 |

## 11. 六维+命名维结论：**全部通过**（无「不通过」项）；双门绿（vlogan Error=0 / lint UNDRIVEN=0 UNUSED=0）；C6 对接逐信号核对表见 §1；ILA 预留信号清单见 §7。E1/E6 合并口径〔D-13〕、E6 仅标志〔D-17〕、32b 回绕〔②-5〕均按裁决落地，无偏离。


