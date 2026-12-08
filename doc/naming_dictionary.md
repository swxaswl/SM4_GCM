# 命名词典（naming_dictionary）

> 依据：PROJECT_RULES §3 命名总则（2026-12-07 用户增补：**风格一致且直观**）+ D-2026-12-07-4。
> 效力：M3 及以后全部 RTL/TB 命名对照本词典；词典外缩写**先入表再使用**（入表走本文件修订+decision_log 记录）。
> M4 gcm_ctr 已过审命名为示例基准。

## 1. 总则

1. **直观**：信号名=「对象_属性/动作」小写下划线结构，望文生义（如 `i_pkt_start`：输入_包_开始）；
2. **一致**：同一对象全工程只用一种写法（词根表唯一），成组信号前缀对齐（如 `i_iv_sid / i_iv_init / i_iv_wr`）；
3. **禁**：单字母/双字母无语义名（`d`、`tmp`、`x1`）、风格混杂（同对象时而全拼时而缩写）、拼音、大小写混拼（除参数/状态常量大写）。

## 2. 模块命名表（M1~M10，源自需求卡）

| 需求卡 | 模块名 | 文件路径 | 功能 |
|---|---|---|---|
| M1 | sm4_gcm_top | rtl/sm4_gcm_top/sm4_gcm_top.sv | 顶层集成 |
| M2 | sm4_key_exp | rtl/sm4_key_exp/sm4_key_exp.sv | 密钥扩展/轮密钥存取 |
| M3 | sm4_enc_core | rtl/sm4_enc_core/sm4_enc_core.sv | SM4 加密轮函数 |
| M4 | gcm_ctr | rtl/gcm_ctr/gcm_ctr.sv | J0/计数器（✅ 已过审，基线示例） |
| M5 | ghash_core | rtl/ghash_core/ghash_core.sv | GHASH/GF(2^128) |
| M6 | gcm_ctl | rtl/gcm_ctl/gcm_ctl.sv | 包级控制 FSM |
| M7 | gcm_axis_if | rtl/gcm_axis_if/gcm_axis_if.sv | AXI-S 接口/存转缓冲（注：需求卡旧名 axis_if，按总则补对象前缀 gcm_，下轮微架构勘误统一） |
| M8 | gcm_regs | rtl/gcm_regs/gcm_regs.sv | 寄存器块（AXI-Lite）（需求卡旧名 axi_lite_regs，同上统一） |
| M9 | gcm_cfg_cdc | rtl/gcm_cfg_cdc/gcm_cfg_cdc.sv | 配置跨域同步（需求卡旧名 cfg_cdc，同上统一） |
| M10 | gcm_err_obs | rtl/gcm_err_obs/gcm_err_obs.sv | 错误统计与观测（需求卡旧名 err_obs，同上统一） |

> 注：M7~M10 的模块名增补对象前缀 `gcm_` 使十模块命名风格一致（功能词对齐 M4/M5/M6）；为**命名勘误**（D-2026-12-07-4），不改功能划分，微架构下轮修订同步。

## 3. 前缀/后缀约定（PROJECT_RULES §3 继承）

| 模式 | 含义 | 示例 |
|---|---|---|
| i_* | 输入信号 | i_pkt_start |
| o_* | 输出信号 | o_ctr_blocks |
| w_* | 内部线网/组合中间量 | w_ctr_base |
| clk_{域} | 时钟 | clk_data、clk_cfg |
| rst_{域}_n | 低有效复位 | rst_data_n |
| ST_ 前缀（大写） | 状态机状态常量 | ST_CTR_IDLE、ST_CTR_RUN |
| 大写 | localparam/常量 | SID_W、IV_W |
| _n 后缀 | 低有效 | rst_data_n |
| _q 后缀 | 寄存器输出（可选，需成组使用） | —（暂不使用，避免风格混杂） |

## 4. 词根与缩写表（表外禁用）

| 词根 | 含义 | 词根 | 含义 |
|---|---|---|---|
| sm4 | SM4 算法 | gcm | GCM 模式 |
| ctr | 计数器（counter） | ghash | GHASH 运算 |
| tag | 认证标签 | iv | 初始向量 |
| j0 | GCM 的 J0 值 | sid | 流 ID（stream id，N=4） |
| pkt | 包（packet） | blk | 块（128b 分组） |
| enc | 加密方向/加密 | dec | 解密方向/解密 |
| key | 密钥 | rk | 轮密钥（round key） |
| ctx | 上下文（context） | err | 错误 |
| ovf | 溢出（overflow） | cnt | 计数（count） |
| cfg | 配置 | cdc | 跨时钟域 |
| reg | 寄存器 | adv | 推进（advance，M4 已用） |
| wr | 写 | rd | 读 |
| start | 开始 | last | 最后 |
| len | 长度 | init | 初始值 |
| valid | 有效（全拼，不用 vld） | ready | 就绪（全拼） |
| sop | 包起始（start of packet） | byp | 旁路（bypass，M6 已用） |
| drop | 丢弃（M6 已用） | rej | 拒绝（reject，M6 已用） |
| ack | 握手应答 | req | 握手请求 |

## 5. 信号命名模式示例（M4 基线）

- 成组对齐：`i_iv_sid / i_iv_init / i_iv_wr`（对象 iv，属性/动作后缀）；
- 对象_动作：`i_pkt_start`、`i_blk_adv`、`i_blk_last`；
- 对象_属性：`o_ctr_blocks`、`o_ctr_valid`、`o_j0`、`o_j0_valid`；
- 参数：`SID_W`、`IV_W`、`BLK_W`（对象_属性 大写）。

## 6. 禁用项清单

1. 单/双字母无语义名（d、q、tmp、x、t1）；
2. 表外缩写（如 vld、cntdwn、sbox——S 盒用 `sbox` 例外已入表？**否**，S 盒词根补录：`sbox` = S 盒、`lmat` = L 线性变换，见本表追加行）；
3. 拼音、驼峰混拼（除 SystemVerilog 类型名如 logic 外，标识符全小写下划线）；
4. 同对象多种写法（如 ctr 与 counter 混用）。

> 追加行（2026-12-07）：`sbox` = SM4 S 盒；`lmat` = SM4 L 线性变换；`fk` / `ck` = 密钥扩展常数（标准命名）；`xreg` = F 函数 32b 轮变量 X（标准教材命名 X0..X35 派生）。
> 追加行 2（2026-12-07，M3 交付词根裁决 D-2026-12-07-5）：`num` = 数量（计数语义仍用 cnt，如错误计数）；`lane` = 每拍并行块通道；`stage` = 流水级；`idx` = 索引；`aad` = 附加认证数据；`addr` = 地址；`tuser` = AXI-S TUSER 信号本名。以上 M3 建议项与 M4/pkg 勘误候选一并**入表解决**，既有模块不返工。
> 追加行 3（2026-12-07，M2 交付词根裁决 D-2026-12-07-6）：`expand` = 密钥扩展（状态名）；`commit` = 提交/生效（状态名）；`bank` = 双缓冲存储体；`h` = GCM Hash 子密钥 H（GCM 标准记号，特例允许单字母，仅限 w_h_*/i_h_* 语境）。词典版本 v1.2。
> 追加行 5（2026-12-07，M5 交付词根裁决 D-2026-12-07-11）：`y` = GHASH 累加值 Y（GCM 标准记号，特例允许单字母，仅限 GHASH 语境）；`exp` = 期望值（expect）；`phase` = 阶段；`tlast` = AXI-S TLAST 信号本名；`pp` = 部分积（partial product）；`red` = 约减（reduction）；`mult` = 乘法；`win` = 窗口（window）。词典版本 v1.3。
> 追加行 6（2026-12-07，M7 交付词根裁决 D-2026-12-07-13）：`axis` = AXI-Stream；`skid` = skid 缓冲；`fifo` = FIFO；`buf` = 缓冲（buffer）；`ram` = RAM；`ptr` = 指针（pointer）；`desc` = 包描述符（descriptor）；`f_` = 函数/任务名前缀（可选，函数语境）。词典版本 v1.4。
> 追加行 7（2026-12-07，D-15 流级节流词根裁决 D-2026-12-07-16）：`strm` = 流（stream，多流语境）；`gap` = 发射间隔。词典版本 v1.5。
> 追加行 8（2026-12-07，M8 交付词根裁决 D-2026-12-07-17）：`_q` = 寄存器输出后缀（M6/M8 已用，业界通用，正式入表；M7 已删者不回加）；`w1c` = 写 1 清零（W1C 寄存器语境）。词典版本 v1.6。
> 追加行 9（2026-12-07，M9 交付词根裁决 D-2026-12-07-20）：`sync` = 同步器；`meta` = 亚稳级；`shadow`/`shd` = 影子寄存器；`fsm` = 状态机；`hold` = 保持；`drain` = 还原/排空；`pend` = 待传累积；`arst` = 异步复位；`sat` = 饱和；`freeze` = 冻结；**M8 追认词**：`snap`/`mask`/`trig`/`soft`/`busy`/`perf`/`byte`/`mode`/`core`/`en`（M8 已用、M9 沿用，追认入表）。词典版本 v1.7。
> 追加行 10（2026-12-07，M10 交付词根裁决 D-2026-12-07-21）：`pulse` = 脉冲；`dbg` = debug 调试（追认，M8 已用）；`flag` = 标志位；`fail` = 失败；`any` = 任一（聚合语义）；`add` = 累加。词典版本 v1.8。

### D-2026-12-07-16 D-15 流级节流收口 + P3 裁决（TC-TP 口径澄清）+ 词根 v1.5
- 事项：小豪 D-15 流级节流交付（3 流交错 40 窗/40 拍零空隙实证、MODE=3 反证 stride-3 契约）报出 P1~P4；P3=包边界残余空隙（≈4 拍/包）与 100G 判据达成性。
- 决策（用户拍板 2026-12-07）：
  1. **P3 = B 口径澄清**：TC-TP 判据口径定为「大包分布下毛吞吐 ≥100Gbps」——激励包长分布=定长 64KB 与随机 ≥1500B 两组（沿用裁决示例值，分布参数可配置〔②-19〕）；**小包吞吐不承诺**（包边界 ≈4 拍空隙致小包拉低，记为已知特性，同单流 34Gbps 档案）；**无 RTL 改动**（A 多包改造/C 空隙压缩不立项）；
  2. **P4 词根入表（词典 v1.5 追加行 7）**：strm/gap；
  3. P1（o_blk_ready_strm 会签）/P2（调度硬契约：同流间隔恰 3 拍、缺窗空槽不他流填入）已同步 M6 唯一作者。
- 影响：TC-TP 激励口径落定（验收矩阵同步）；D-12 聚合 100G 判据在大包口径下维持；M6 路径不变继续。
> 追加行 4（2026-12-07，装载通道/读出缓存词根裁决 D-2026-12-07-7）：`load` = 装载（load，M2→M3 轮密钥装载通道 rk_load 对象词根、ST_KEY_LOAD 状态名）；`sel` = 选择（select，bank_sel 活跃存储体选择；既有 w_bank_sel 用法追认 + 新端口 o_rk_bank_sel）。词典版本仍为 v1.2。

---
*维护：词根增补走本文件修订 + decision_log 记录；命名争议以「直观+一致」双准则裁决。*
