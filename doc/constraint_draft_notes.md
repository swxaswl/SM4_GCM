# SM4-GCM 约束草案说明与清单（constraint_draft_notes）

> **性质**：`constr/sm4_gcm_top.xdc`（草案 DRAFT v0.1）的配套说明文档；设计门 D-2026-12-07-1 关闭条件之一（约束草案）的交付物。
> **日期**：2026-12-07｜**编制**：小涛（综合实现与上板）｜**状态**：草案，全部时序例外**待用户签字**（PROJECT_RULES §10 红线 4：时序例外不可由 AI 决定）。
> **依据**：PROJECT_RULES §1 事实表 / §8 约束规范 / §10 红线；doc/microarch_v0.3.md §5 CDC 落点表（C1~C8）；doc/resource_timing_estimate_v0.3.md。

---

## 1. 约束清单表

> 「签字人状态」列：**待签** = 属规则 §10 红线 4（时序例外）或红线 2（引脚/电平），须用户签字后生效；照录事实表 = 数值来源为已确认事实表，仍需用户确认登记。

| # | 约束（XDC 行/节） | 类型 | 理由 | 依据条目 | 签字人状态 |
|---|---|---|---|---|---|
| S1 | `create_clock clk_data -period 5.000`（§1） | 时钟定义 | 数据域 200MHz，周期 5.000ns 照录事实表，红线不改 | 事实表 §1；〔答 3.1〕 | 照录事实表（确认登记） |
| S2 | `create_clock clk_cfg -period 10.000`（§1） | 时钟定义 | 配置域 100MHz，周期 10.000ns 照录事实表，红线不改 | 事实表 §1；〔答 3.3/3.5〕 | 照录事实表（确认登记） |
| S3 | `set_clock_groups -asynchronous`（§2） | 时序例外 | 两域异步、无固定相位关系，跨组路径不做时序分析；与 set_max_delay 互斥（TIMING-24），A/B 方案取舍见 §2 决策点 O-1 | 事实表 §1（③-7 CDC 裁决）；微架构 v0.3 §0 | **待签**（红线 4） |
| S4 | `set_false_path -from [get_ports i_rst_n]`（§3.1） | 时序例外 | 异步复位断言路径无相位关系、无时序意义；释放安全由 M1/M9 同步释放电路承担；非掩盖违例（无违例对象） | 事实表 §1〔答 3.4/②-12〕；微架构 v0.3 §1.1 | **待签**（红线 4） |
| S5 | 复位同步器输出 false_path 模板（§3.2）【待 RTL 启用】 | 时序例外 | 域内派生复位 rst_data_n/rst_cfg_n 断言异步传播不检查；释放的 recovery/removal 按 UG903 常规保留 | 微架构 v0.3 §5 复位跨域条目、C4 | **待签**（红线 4） |
| S6 | I/O 引脚/IOSTANDARD 占位（§4.1/§4.2）【待原理图】 | 物理约束 | 引脚号/电平标准只能来自原理图与数据手册；原理图未提供，零猜测 | 规则 §8；红线 2 | **待签**（待原理图后补全） |
| S7 | set_input_delay / set_output_delay 占位（§4.3）【待规格】 | 接口时序 | 外部器件时序规格（Tco/Tsu/走线）未提供，无法定量 | 规则 §8 | **待签**（待数据手册） |
| C1 | 密钥 128b×4 握手：req/ack false_path + 数据总线 set_max_delay -datapath_only 2.5ns 模板（§5 C1）【待 RTL 启用】 | 时序例外 | req/ack 已双 FF 同步；数据在 req 保持期稳定，max_delay 只限位间 skew 防采样错位（良性例外） | ③-7（密钥=多比特握手）；微架构 v0.3 §5 C1 | **待签**（红线 4） |
| C2 | IV 初值 96b×4 握手：同 C1 模板（§5 C2）【待 RTL 启用】 | 时序例外 | 同 C1（可与 C1 合并同一握手帧） | ③-7（控制多比特=握手）；微架构 §5 C2 | **待签**（红线 4） |
| C3 | MODE/CORE_EN 单比特：双 FF 首级 false_path（或 max_delay 10ns 备选）（§5 C3）【待 RTL 启用】 | 时序例外 | 单比特双 FF 同步后无位间 skew 问题；包边界采样生效 | ③-7（控制单比特=双 FF）；〔②-8〕；微架构 §5 C3 | **待签**（红线 4） |
| C4 | 软复位 SOFT_RST：异步断言 false_path（§5 C4，或并入 S5）【待 RTL 启用】 | 时序例外 | 断言异步传播不检查；释放经同步器，recovery/removal 保留 | ③-7（软复位=异步断言+同步释放）；〔②-12〕；微架构 §5 C4 | **待签**（红线 4） |
| C5 | STATUS/ERR_FLAG 影子→双 FF：首级 false_path（§5 C5）【待 RTL 启用】 | 时序例外 | 读一致性由影子寄存器保证；跨组无相位关系 | ③-7（状态回读=双 FF+影子）；微架构 §5 C5 | **待签**（红线 4） |
| C6 | 计数器快照：req/ack false_path + 快照数据 set_max_delay -datapath_only 5.0ns 模板（§5 C6）【待 RTL 启用】 | 时序例外 | 快照在计数器冻结后传送、数据稳定；max_delay 限位间 skew 保 TC-OBS-1 读一致 | ③-7（计数器=握手快照）；〔②-5〕；微架构 §5 C6 | **待签**（红线 4） |
| C7 | 错误脉冲 E1~E6：无独立例外，归并 C5（§5 C7） | 说明 | 脉冲不直接跨域（防单拍丢失），经粘滞位/计数器走 C5 回读 | ③-7；微架构 §5 C7 | **待签**（随 C5） |
| C8 | 换钥/包边界回执：无独立例外，归并 C5（§5 C8） | 说明 | 域内状态入影子后经 C5 路径回读 | ③-7；微架构 §5 C8 | **待签**（随 C5） |
| B1 | 【备选方案 B】撤销 clock groups、逐路径 false_path + max_delay + set_bus_skew（§6，注释态） | 时序例外（备选） | 仅当签核裁决要求保留数据总线可量化 skew 约束时启用；与 S3 互斥 | 决策点 O-1 | **待签**（裁决 A/B） |

---

## 2. 开放决策点与未决项

| # | 项 | 说明 | 建议 | 状态 |
|---|---|---|---|---|
| O-1 | **方案 A/B 取舍**：`set_clock_groups -asynchronous`（A，覆盖面全、简单）vs 逐路径 false_path + `set_max_delay -datapath_only`（B，可量化 skew） | Vivado 中 clock groups 优先级最高、覆盖同路径 set_max_delay（TIMING-24），A/B 不可同时生效；微架构 §5 C1/C2/C6 的 max_delay 需求在 A 下不生效（握手协议仍功能安全） | 推荐 **A**（异步无相位关系 + 握手/快照协议已保证数据稳定，skew 风险由「数据保持期稳定」结构性消除；B 的 max_delay 仅在无保持期保证的场景才必须）；若用户要求 B，XDC §6 启用 | **待用户裁决签字** |
| O-2 | 例外对象选择器精确化 | C1~C8、S5 模板的 get_cells/get_pins 层次名待 M1~M10 编码完成后按实际名精确化 | RTL 落地后由小涛更新 XDC 并跑 report_exceptions / report_cdc 归类核对（TC-CDC-1） | 待 RTL |
| O-3 | I/O 约束补全 | 引脚/IOSTANDARD/接口时序待原理图与数据手册（规则 §8 红线 2：不猜） | 收到原理图后补全 §4 并送签 | 待原理图 |
| O-4 | 复位恢复时间检查口径 | §3.1 false_path 会一并关闭 i_rst_n 的 recovery 检查；备选 max_delay 8.0ns 可保留上界检查 | 默认 false_path（异步断言无检查意义）；签核时确认 | **待签** |
| O-5 | XDC 语法验证 | **已关闭**：Vivado 2023.2 read_xdc 通过（0 error/0 critical warning，时钟/例外落账正确，见 §3）；C1~C8 模板启用后需二次复核 | 二次复核并入 O-2 | 已关闭（模板部分随 O-2） |

---

## 3. 验证记录

- **语法自查（已执行）**：
  - 全文 TCL 语法结构核对：`create_clock` / `set_clock_groups`（多行续行 `\`）/ `set_false_path` 命令与选项拼写、方括号/花括号配对逐条核对无误；
  - 对象相关约束（get_cells/get_pins 层次选择器）全部为注释模板【待 RTL 落地后启用】，不会因对象为空报 "No valid object(s)"；
  - 生效行仅 4 条：2×`create_clock`（顶层时钟端口 i_clk_data/i_clk_cfg，M1 端口清单确定存在）、1×`set_clock_groups`（引用两条已定义时钟）、1×`set_false_path -from [get_ports i_rst_n]`（M1 端口确定存在）——综合/实现读入时对象均存在，无空对象风险。
- **Vivado 2023.2 read_xdc 验证（已执行，通过）**：
  - 环境：本机 Vivado **v.2023.2 (win64) Build 4029153**（与事实表「综合器 Vivado 2023.2」同版本），器件 xcu250-figd2104、速度文件 **-2L**、温度级 E——与定版器件一致；
  - 验证方法：临时桩模块 `sm4_gcm_top`（temp 目录，含 i_clk_data/i_clk_cfg/i_rst_n 与双域寄存器，**不触碰工程 RTL**）`synth_design` 后 `read_xdc D:/DeepSeekWork/SM4_GCM/constr/sm4_gcm_top.xdc`；
  - **结果：`Parsing XDC File ... Finished Parsing XDC File`，exit 0，日志 0 error / 0 critical warning**（唯一 WARNING Synth 8-7080 为桩设计过小的并行综合提示，与 XDC 无关）；
  - `report_clocks`：clk_data **5.000ns**、clk_cfg **10.000ns**，来源端口 i_clk_data/i_clk_cfg——照录事实表数值正确；
  - `report_exceptions`：`[get_ports i_rst_n] → * ` false_path（Setup/Hold 均 false）与 clk_data↔clk_cfg 双向 **clock_group** 例外均正确登记（桩设计无真实跨域路径，Status 列 "Non-existent path" 为桩上正常现象，例外对象本身已落账）；
  - `check_timing`：unconstrained_internal_endpoints = **0**；no_input_delay 提示仅指向桩自身 i_d 端口（本应在 §4 I/O 约束补全，属预期占位）与 i_rst_n（已 false_path，MEDIUM 级提示，与 §3.1 设计意图一致）；
  - 验证记录日志：`C:\Users\songwenlong\AppData\Local\Temp\opencode\xdc_check\.vivado-ai\`（vivado 会话日志）。
- **验证局限（如实说明）**：本次验证证明 XDC **语法可被 Vivado 2023.2 读入且生效行对象落账正确**；C1~C8/S5 的对象选择器模板未启用（待 RTL），启用后须再跑 read_xdc + report_exceptions + report_cdc（TC-CDC-1）复核。

---

## 4. 红线自查（PROJECT_RULES §8 / §10）

1. 时钟/复位数值照录事实表（clk_data 200MHz、clk_cfg 100MHz、异步低有效同步释放），零改动；
2. 每条 false path / max delay 写明理由；签字人栏全部「待签」，未替用户决定任何时序例外（红线 4）；
3. 无「靠新增时序例外消违例」的约束——本草案在 RTL/实现前编制，不存在掩盖对象；后续实现门若出违例，禁止用新增例外掩盖，走时序收敛建议回流（规则 §8）；
4. 引脚号/电平标准全部占位「待原理图」，零猜测（红线 2）；
5. C1~C8 每条有对应约束或说明（C7/C8 归并 C5 已注明理由）；
6. 本清单不改需求卡/验收矩阵/微架构/ICD/decision_log（仅读取引用）。

---

## 5. 签字记录（D-2026-12-07-3，用户拍板 2026-12-07）

- **O-1 裁决 = 方案 A**：`set_clock_groups -asynchronous` 全覆盖；方案 B（逐路径 max_delay/bus_skew）作废留档；C1/C2/C6 的 max_delay 需求在 A 下不生效，由握手/快照协议结构性消 skew 论证兜底；
- **时序例外 S3/S4/S5/C1~C8 共 11 条全文签字生效**（签字人：用户，2026-12-07）；`constr/sm4_gcm_top.xdc` 内签字人栏已同步更新；
- I/O 约束维持「待原理图」占位，原理图/数据手册到货后补签；
- O-2（C1~C8 对象选择器精确化）维持开放：RTL 落地后二次 read_xdc + report_cdc 复核（TC-CDC-1）。

*（完）编制：小涛｜2026-12-07｜随 `constr/sm4_gcm_top.xdc` 草案 v0.1 与 `doc/resource_timing_estimate_v0.3.md` 一并送签。已签收：用户 2026-12-07（O-1=方案 A、11 条例外全文签字）。*
