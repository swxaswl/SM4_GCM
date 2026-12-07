# M4 `gcm_ctr` RTL 自审清单（PROJECT_RULES §5.2：接口 / 位宽 / 复位 / CDC / 可综合性）

> 模块：`rtl/gcm_ctr/gcm_ctr.sv`（M4，单方向实例，N=4 流上下文）；全局参数包：`rtl/sm4_gcm_pkg.sv`。
> 依据：doc/microarch_v0.3.md §2 M4；doc/icd_draft_v0.1.md（ICD v0.4）；寄存器映射冻结（D-2026-12-07-1 A）。
> 编码规范：PROJECT_RULES §3/§4。自审人：xiaoliu（RTL 设计），日期：2026-12-07。
> 结论标记：**通过** / 不通过（本次无不通过项）。

## 1. 接口维 —— **通过**
| 检查项 | 结论 |
|---|---|
| 端口命名：数据信号 i_/o_ 前缀、内部信号 w_ 前缀、时钟 clk_data、复位 rst_data_n〔规则 §3〕 | ✅ |
| 功能端口与微架构 v0.3 §2 M4 输入输出一致：`i_pkt_start`/`i_sid`/`i_payload_blocks`/`o_ctr_blocks`/`o_j0`/`o_err_len_overflow` | ✅ 全部具备 |
| 接口补充项均为实现 4 块/拍预递增〔答 4.3〕与 E_K(J0) 空闲槽调度〔R-6=方案①〕所需最小控制：`i_iv_wr/i_iv_sid/i_iv_init`（IV 初值配置〔②-6〕）、`i_blk_adv/i_blk_last`（块消费节拍）、`o_ctr_valid/o_sid/o_j0_valid` | ✅ 未触碰任何已冻结的顶层/协议接口（本模块为核内部件，ICD §1/§2 顶层清单零增删） |
| valid 类输出（o_j0_valid / o_ctr_valid / o_err_len_overflow）产生不依赖任何输入推进信号的组合逻辑〔规则 §4.5〕 | ✅ 均为状态寄存器译码/寄存输出 |
| 接口契约已注释固化：i_pkt_start 仅 ST_CTR_IDLE 采样；i_blk_adv 仅 ST_CTR_RUN 且 o_ctr_valid≠0；J0 登记 1 拍延迟 | ✅ |

## 2. 位宽维 —— **通过**
| 检查项 | 结论 |
|---|---|
| IV=96b〔答 1.6〕；J0/CTR 块=128b〔标准〕；块计数字段=32b〔标准〕；SID=2b〔U-4 已签〕；载荷块数=36b（PKT_LEN 36b 字节粒度换算〔D-7 已签关闭〕） | ✅ 与 ICD §3/微架构逐位一致 |
| o_ctr_blocks=4×128b=512b；拼接位宽核算 4×(96+32)=512，无截断/补零歧义 | ✅ |
| 超限阈值 MAX_PAYLOAD_BLOCKS=36'h0_FFFF_FFFE=2^32-2〔答 1.8〕；块计数首值 2、末值 2^32-1，32b 计数不回绕 | ✅ |
| 全部端口/信号位宽显式声明，无依赖默认 1 位〔规则 §4.1〕 | ✅ |

## 3. 复位维 —— **通过**
| 检查项 | 结论 |
|---|---|
| 复位样式：`always_ff @(posedge clk_data or negedge rst_data_n)` 异步断言；同步释放在 M1/M9 复位派生点完成（本模块不重复实现释放同步器）〔答 3.4/②-12〕 | ✅ |
| 复位清零覆盖全部状态：FSM→ST_CTR_IDLE、IV 计数器×N、w_pkt_iv/w_ctr_base/w_blk_rem/o_j0/o_sid/o_ctr_blocks 全清 0 | ✅ |
| 软复位（全核、同步释放〔②-12〕）经 M9 派生的 rst_data_n 等效生效；M4 无跨包残留（状态与块计数随复位归位），支撑「在途数据不出现于输出」〔R3.4〕 | ✅ |
| 每包起始状态确定（ST_CTR_IDLE 采样 i_pkt_start，w_blk_rem 重新装载），无依赖复位残留的包间状态 | ✅ |

## 4. CDC 维 —— **通过**
| 检查项 | 结论 |
|---|---|
| 本模块单时钟域 clk_data，一个 always 块只描述同一时钟域〔规则 §4.6〕 | ✅ |
| 跨域输入 i_iv_wr/i_iv_sid/i_iv_init 为 M9 cfg_cdc 握手落地后的 clk_data 域信号（落点表 §5 C2：IV 初值 96b×4=控制多比特握手），模块内无直接采样 clk_cfg 域信号、无组合逻辑跨时钟域〔规则 §4.2/§4.4〕 | ✅ |
| 无绕过 M9 的跨域连线；IV 初值写入仅经 M9 握手通道 | ✅ |
| 复位跨域按分域派生 rst_data_n（异步断言+同步释放）〔§5 复位跨域条目〕 | ✅ |

## 5. 可综合性维 —— **通过**
| 检查项 | 结论 |
|---|---|
| 禁原语例化〔②-13〕；无 $display/#delay/系统任务/不可综合语句〔规则 §4.9〕 | ✅ |
| 时序逻辑 always_ff + 非阻塞；组合逻辑 always_comb 且全赋值（o_ctr_valid 四项拼接整体赋值），无锁存器〔规则 §4.7〕 | ✅ |
| 状态机 4 态（ST_CTR_IDLE/J0/RUN/OVF）、case 覆盖全部编码并含 default、非法态自恢复〔规则 §4.3〕 | ✅ |
| IV 计数器为寄存器阵列（行为级，4×96b=384b FF），无 RAM/FIFO 推断需求 | ✅ |
| 块号推进为 4 路并行 32b 常量加法（基值+4..+7）+ 1 路基值+4，进位链路径，200MHz 预估可收敛（（估算），待小涛实现门确认） | ✅（预估） |
| vlogan 编译证据：`vlogan -full64 -sverilog -timescale=1ns/1ps -work lib_rtl`（10.10.30.100，VCS V-2023.12-SP1）VLOGAN_EXIT=0，**error=0、RTL warning=0**（仅环境级 Warning-[LNX_OS_VERUN]，与 RTL 无关）；日志：服务器 `sim/vlogan_m4/vlogan_m4.log` | ✅ |

## 附：IV 计数器行为核对（②-6 答 / 答 4.3，验收标准第 4 条）
| 行为 | 实现 | 结论 |
|---|---|---|
| J0 = {IV_ctr, 32'h1}〔标准〕 | 包启动拍寄存 `o_j0<={w_iv_ctr[i_sid], CNT_J0}` | ✅ |
| CTR 从 J0+1 起递增〔答 4.3〕 | 首拍块号={IV,32'h2..32'h5}=J0+1 起，每拍 +4 预递增 {c,c+1,c+2,c+3} | ✅ |
| 核内 IV 计数器自动递增、每包编号〔②-6〕 | 每流独立 w_iv_ctr[N]，包启动拍 +1（该包锁定旧值，下一包用新值） | ✅ |
| 初值寄存器配置〔②-6〕 | i_iv_wr/i_iv_sid/i_iv_init 写入（M8 IV_INITn→M9 握手→M4），IV_RELOAD 语义经同通道重载 | ✅ |
| 每流独立、N=4 参数化〔②-22〕 | STREAM_NUM/SID_W 参数化，默认 N=4 | ✅ |
| 载荷块数 >2^32-2 报错〔答 1.8〕 | ST_CTR_OVF：o_err_len_overflow 1 拍脉冲（E1），拒包不消耗 IV 编号；64KB 包长上限后恒满足，保留标准合规兜底 | ✅ |

## 缺陷修复记录（DEF-2026-12-07-1，2026-12-07，修复人：xiaohao）

| 项 | 内容 |
|---|---|
| 缺陷编号 | DEF-2026-12-07-1（o_ctr_blocks 输出端口无驱动，仿真恒 X） |
| 修复原则 | 最小改动：只补驱动缺口 + 清冗余寄存器；不改接口端口名/宽度（冻结基线）、不改时序结构/状态机、不动命名（词典 v1.1）、不碰 M2/M3、不动 TB/仿真 |
| 修复方案 | 缺陷单建议②：FF 直写端口（与契约「o_ctr_blocks 为寄存器输出」一致），并删除 3 个只写不用的冗余寄存器 |

**逐行改动说明**（rtl/gcm_ctr/gcm_ctr.sv，diff：13 行增删，仅本文件）：

| # | 位置（修复前） | 改动 | 理由 |
|---|---|---|---|
| 1 | 行 91-93 声明段 | 删除 `w_sid`/`w_j0`/`w_ctr_blocks` 3 行声明 | 只写不用的冗余寄存器（lint UNUSED×3），w_j0/w_sid 与 o_j0/o_sid 重复登记 |
| 2 | 行 106-108 复位段 | 删除 `w_sid/w_j0/w_ctr_blocks <= '0;`，新增 `o_ctr_blocks <= '0;` | 冗余寄存器随删；补输出寄存器复位清零（保持「复位覆盖全部状态/在途数据不出现于输出」） |
| 3 | 行 131/135（ST_CTR_IDLE） | 删除 `w_sid <= i_sid;`、`w_j0 <= {w_iv_ctr[i_sid], CNT_J0};` | 与同拍 `o_sid`/`o_j0` 寄存完全重复 |
| 4 | 行 140-143（ST_CTR_IDLE） | `w_ctr_blocks <= {...}` → `o_ctr_blocks <= {...}`（拼接表达式原样不动） | **修复点**：块号 FF 直写输出端口，补上驱动缺口 |
| 5 | 行 171-174（ST_CTR_RUN） | `w_ctr_blocks <= {...}` → `o_ctr_blocks <= {...}`（拼接表达式原样不动） | 同上 |

**lint 前后对比**（verilator --lint-only -sv -Wall，判据〔lessons_learned 2026-12-07-2〕）：

| 项 | 修复前（sim/logs/20261207_tb_unit_gcm_ctr/lint_m4.log） | 修复后（服务器 sim/vlogan_m4_fix/lint_m4_fix.log） |
|---|---|---|
| UNDRIVEN | 1（o_ctr_blocks，行 55） | **0** |
| UNUSED | 3（w_sid 行 91 / w_j0 行 92 / w_ctr_blocks 行 93） | **0** |
| %Warning 总数 | 4（Exiting due to 4 warning(s)） | **0**（日志空，VERILATOR_EXIT=0） |

**修复后编译证据**：`vlogan -full64 -sverilog -timescale=1ns/1ps -work lib_rtl`（10.10.30.100，VCS V-2023.12-SP1）VLOGAN_EXIT=0、**RTL error=0、RTL warning=0**（仅环境级 Warning-[LNX_OS_VERUN]，与 RTL 无关）；日志：服务器 `sim/vlogan_m4_fix/vlogan_m4_fix.log`。复跑脚本：`scripts/remote_vlogan_check_m4_fix.py`。

**接口/时序影响核对**：端口清单零增删（o_ctr_blocks 仍为 4×128b 寄存器输出，装载/推进拍序不变：ST_CTR_J0 拍完成装载、ST_CTR_RUN 起可用，1 拍 J0 登记延迟）；块号数值通路表达式未动，仅写入对象由冗余寄存器改为端口本身。待办：小孙回归 TC-INFR-1（关闭判据见缺陷单 §5）；小刘交叉验证。

## 遗留/移交项（非本模块职责）
1. E_K(J0) 空闲槽调度器（R-6 方案①的回收标签逻辑）在 M6/M3 调度侧实现，M4 仅提供 o_j0/o_j0_valid；
2. 超限/丢包总控（E1→丢包路径）在 M6；M4 只出脉冲；
3. 块号路径 200MHz 时序收敛由小涛实现门签核（本自审为（估算）预估）；
4. 单元验证（tb/unit/tb_unit_gcm_ctr.sv）由验证侧（小孙）按验证计划实施，本阶段不写 TB。
