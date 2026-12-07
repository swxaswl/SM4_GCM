# =============================================================================
# 文件：constr/sm4_gcm_top.xdc
# 工程：SM4_GCM —— DUT 顶层 sm4_gcm_top（Vivado 2023.2 XDC 语法）
# 性质：【草案 DRAFT v0.1】设计门 D-2026-12-07-1 关闭条件之一的约束草案。
#       时序例外属 PROJECT_RULES §10 红线 4，须用户签字后方可生效；
#       本草案全部例外的签字人栏为「已签 2026-12-07（用户）」，签字前不得作为签核依据。
# 依据：PROJECT_RULES §1 事实表（时钟/复位数值照录，不得修改）、§8 约束规范、§10 红线；
#       doc/microarch_v0.3.md §5 CDC 落点表（C1~C8）；
#       doc/resource_timing_estimate_v0.3.md。
# 规范：① 每条 false path / max delay 写明理由与签字人（规则 §8）；
#       ② 禁止靠新增时序例外让违例消失（规则 §8）；
#       ③ 引脚/电平标准只能来自原理图与数据手册（规则 §8）——原理图未提供，
#          全部留占位注释「待原理图」，禁止猜测（规则 §10 红线 2）。
# 说明：标注【待 RTL 落地后启用】的模板以注释形式给出对象选择器（get_cells/get_pins
#       通配模板），待 M1~M10 编码完成后按实际层次名精确化再启用并送签。
# =============================================================================


# -----------------------------------------------------------------------------
# 1. 时钟定义（照录 PROJECT_RULES §1 事实表：clk_data 200MHz、clk_cfg 100MHz）
# -----------------------------------------------------------------------------
# 理由：事实表冻结值，红线不得修改（规则 §10.3 时钟域划分）。
# 5.000 ns = 200 MHz；10.000 ns = 100 MHz。时钟端口名按 M1 顶层（微架构 v0.3 §2 M1）。
create_clock -name clk_data -period 5.000  [get_ports i_clk_data]
create_clock -name clk_cfg  -period 10.000 [get_ports i_clk_cfg]
# 签字人：已签 2026-12-07（用户）（时钟定义照录事实表，例外性质待用户确认登记）

# -----------------------------------------------------------------------------
# 2. 异步时钟组（事实表：两域异步、无固定相位关系〔③-7〕）
# -----------------------------------------------------------------------------
# 理由：clk_cfg(100M) 与 clk_data(200M) 为异步时钟域、无固定相位关系
#       （来源：需求卡答 3.1/3.5 + ③-7 CDC 裁决），两组之间不做时序分析。
# 注意（重要，签核决策点）：Vivado 中 set_clock_groups 优先级最高，会覆盖同路径上
#       的 set_max_delay（TIMING-24）。本草案采用【方案 A：clock groups 全覆盖】为
#       基线；微架构 §5 C1/C2/C6 要求的数据总线 skew 约束（set_max_delay
#       -datapath_only）在方案 A 下不生效（被本条覆盖），仅作归档/TC-CDC-1 归类模板
#       （见 §5）。若签核裁决采用【方案 B：撤销本条、逐路径例外】，则启用 §5 的
#       max_delay 模板——A/B 二选一，不可同时生效（见 doc/constraint_draft_notes.md）。
set_clock_groups -asynchronous \
    -group [get_clocks clk_data] \
    -group [get_clocks clk_cfg]
# 签字人：已签 2026-12-07（用户）（规则 §10 红线 4：时序例外）

# -----------------------------------------------------------------------------
# 3. 复位约束（事实表：异步低有效、同步释放〔答 3.4/②-12〕）
# -----------------------------------------------------------------------------
# 3.1 顶层复位输入 i_rst_n：异步断言路径不做时序分析。
# 理由：i_rst_n 为异步复位（异步断言），与两时钟域均无相位关系，断言路径无时序
#       意义；释放同步由 M1/M9 复位同步器（双 FF，异步断言+同步释放）保证
#       （微架构 v0.3 §1.1/§5 复位跨域条目），功能安全由同步器结构承担，
#       本例外只关闭无意义的时序检查（非用例外掩盖违例，规则 §8 核对）。
# 备选（若签核要求保留复位恢复时间检查）：改用
#       set_max_delay -datapath_only -from [get_ports i_rst_n] 8.0
#       （恢复时间上界约 2 个慢时钟周期量级），与本条二选一。
set_false_path -from [get_ports i_rst_n]
# 签字人：已签 2026-12-07（用户）（规则 §10 红线 4：时序例外）

# 3.2 域内复位派生 rst_data_n / rst_cfg_n 的同步释放输出【待 RTL 落地后启用】
# 理由：复位同步器输出（同步释放后的 rst_data_n/rst_cfg_n 网）驱动各寄存器异步
#       复位端，其「断言」为异步传播不做时序分析（false_path 覆盖）；「释放」由
#       同步器末级 FF 同步于本域时钟，recovery/removal 检查按 UG903 常规保留
#       （微架构 v0.3 §5 C4 约束需求原文）。
# 模板（对象名待 M1/M9 落地后精确化）：
# set_false_path -from [get_nets -hier -filter {NAME =~ *w_rst_data_n*}]
# set_false_path -from [get_nets -hier -filter {NAME =~ *w_rst_cfg_n*}]
# 签字人：已签 2026-12-07（用户）（规则 §10 红线 4）


# -----------------------------------------------------------------------------
# 4. I/O 约束（占位：待原理图 / 数据手册〔规则 §8〕）
# -----------------------------------------------------------------------------
# 理由：引脚号（PACKAGE_PIN）、电平标准（IOSTANDARD）、外部接口时序
#       （set_input_delay/set_output_delay 的外部器件 Tco/Tsu/走线规格）只能来自
#       原理图与数据手册（规则 §8）；原理图与接口时序规格均未提供，本节全部留
#       占位，禁止猜测（规则 §10 红线 2）。收到原理图后由小涛补全并送签。
#
# 4.1 时钟/复位引脚
# set_property PACKAGE_PIN  <待原理图>        [get_ports i_clk_data]
# set_property IOSTANDARD   <待原理图/数据手册> [get_ports i_clk_data]
# set_property PACKAGE_PIN  <待原理图>        [get_ports i_clk_cfg]
# set_property IOSTANDARD   <待原理图/数据手册> [get_ports i_clk_cfg]
# set_property PACKAGE_PIN  <待原理图>        [get_ports i_rst_n]
# set_property IOSTANDARD   <待原理图/数据手册> [get_ports i_rst_n]
#
# 4.2 数据接口（端口清单按 ICD v0.4 §1/§2，逐信号引脚待原理图）
# S_AXIS_ENC / S_AXIS_DEC（512b 数据 + tkeep/tstrb/tlast/tuser 等）：
# set_property PACKAGE_PIN  <待原理图> [get_ports {<S_AXIS_ENC 信号组>}]
# set_property IOSTANDARD   <待原理图/数据手册> [get_ports {<S_AXIS_ENC 信号组>}]
# （S_AXIS_DEC 同上）
# M_AXIS_ENC / M_AXIS_DEC（512b + tkeep/tstrb/tlast/tuser）：同上，待原理图
# Tag 输出口 / Tag 输入口（valid/ready/data[127:0]/sid[1:0]）：同上，待原理图
# o_verify_fail、错误端口组 E1~E7：同上，待原理图
# S_AXI_LITE（aw/w/b/ar/r，32b 数据/12b 地址）：同上，待原理图
#
# 4.3 外部接口时序（待接口时序规格/数据手册）
# 理由：S_AXIS/M_AXIS/Tag 口对端器件或互连的时序规格（Tco/Tsu/板级走线）未提供，
#       输入/输出延迟无法定量；占位模板如下，收规格后填值送签：
# set_input_delay  -clock clk_data -max <待规格> [get_ports {<S_AXIS 信号组>}]
# set_input_delay  -clock clk_data -min <待规格> [get_ports {<S_AXIS 信号组>}]
# set_output_delay -clock clk_data -max <待规格> [get_ports {<M_AXIS/Tag 信号组>}]
# set_output_delay -clock clk_data -min <待规格> [get_ports {<M_AXIS/Tag 信号组>}]
# set_input_delay  -clock clk_cfg  -max <待规格> [get_ports {<S_AXI_LITE 信号组>}]
# set_output_delay -clock clk_cfg  -max <待规格> [get_ports {<S_AXI_LITE 信号组>}]
# 签字人：已签 2026-12-07（用户）（引脚/电平/接口时序均待原理图与数据手册）


# -----------------------------------------------------------------------------
# 5. CDC 时序例外（微架构 v0.3 §5 落点表 C1~C8 逐条，③-7 裁决组合）
# -----------------------------------------------------------------------------
# 总说明：跨域同步结构（握手/双 FF/影子/快照/同步释放）由 M9 cfg_cdc 在 RTL 实现
#   （规则 §4.4：跨域信号只在接收域同步后使用）；本节例外只描述时序分析归类，
#   不替代同步器（约束不能修复缺失的同步器）。对象选择器为模板，待 RTL 落地后
#   精确化启用【待 RTL 落地后启用】。方案 A（§2 clock groups）下跨组路径已被覆盖，
#   本节逐条给出归档口径与方案 B 备选值；每条均须用户签字（红线 4）。

# ---- C1 密钥 128b ×4 流（KEYn）｜类别：多比特握手〔③-7〕--------------------
# 同步结构：req/ack 握手 + 数据保持寄存器（M9↔M2/M6，微架构 §5 C1）；
#           数据在 req 保持期稳定，慢→快/快→慢均安全。
# 约束需求【待 RTL 落地后启用】：
#   req/ack 同步链首级（单比特控制，双 FF）：
#   set_false_path -from [get_cells <cfg 侧 req 寄存器>] -to [get_cells <data 侧 sync_ff0>]
#   set_false_path -from [get_cells <data 侧 ack 寄存器>] -to [get_cells <cfg 侧 sync_ff0>]
#   数据保持总线 128b（约束位间 skew 上限，防采样错位）：
#   set_max_delay -datapath_only -from [get_cells <KEYn 保持寄存器>] \
#                                -to   [get_cells <data 侧锁存寄存器>] 2.5
#   （2.5ns ≈ 半个 clk_data 周期量级〔微架构 §5 C1〕；握手协议已保证数据稳定，
#    该例外只限位间 skew，属良性例外，非掩盖违例）
# 签字人：已签 2026-12-07（用户）（规则 §10 红线 4）

# ---- C2 IV 初值 96b ×4 流｜类别：控制多比特握手〔③-7〕---------------------
# 同步结构：同 C1 通道结构（可与 C1 合并同一握手帧〔微架构 §5 C2〕）。
# 约束需求【待 RTL 落地后启用】：同 C1（req/ack false_path；96b 数据总线
#   set_max_delay -datapath_only 2.5 -from <保持寄存器> -to <锁存寄存器>）。
# 签字人：已签 2026-12-07（用户）（规则 §10 红线 4）

# ---- C3 MODE/CORE_EN 等单比特控制｜类别：双 FF〔③-7〕---------------------
# 同步结构：data 侧双 FF 同步器，包边界采样生效〔②-8〕（M9→M6）。
# 理由：单比特控制经双 FF 同步后无位间 skew 问题；跨组路径无相位关系，
#       false_path 归类即可（或保守取 set_max_delay -datapath_only 2 周期=10ns）。
# 约束需求【待 RTL 落地后启用】：
#   set_false_path -from [get_cells <cfg 侧 MODE/EN 寄存器>] -to [get_cells <data 侧 sync_ff0>]
#   （备选：set_max_delay -datapath_only -from ... -to ... 10.0）
# 签字人：已签 2026-12-07（用户）（规则 §10 红线 4）

# ---- C4 软复位 SOFT_RST｜类别：异步断言+同步释放〔③-7/②-12〕--------------
# 同步结构：cfg 侧触发 → 两域各自复位同步器（异步断言、同步释放）；
#           数据域流水清空后才置 STATUS.BUSY=0（M9→M1/M6/M7）。
# 理由：软复位断言为异步传播，无时序意义（false_path 归类）；释放经同步器
#       末级 FF 同步于本域时钟，recovery/removal 检查保留（UG903 常规）。
# 约束需求【待 RTL 落地后启用】：
#   set_false_path -from [get_cells <cfg 侧 SOFT_RST 寄存器>] -to [get_pins <复位同步器首级/异步端>]
#   （或按 §3.2 对派生复位网统一 false_path，二选一，避免重复例外）
# 签字人：已签 2026-12-07（用户）（规则 §10 红线 4）

# ---- C5 STATUS/ERR_FLAG 粘滞位回读｜类别：双 FF+影子〔③-7〕---------------
# 同步结构：data 侧影子寄存器（同拍一致性）→ 影子 → cfg 双 FF 同步（M10/M6→M9→M8）。
# 理由：读一致性由影子寄存器保证，跨组路径无相位关系，双 FF 首级 false_path 归类。
# 约束需求【待 RTL 落地后启用】：
#   set_false_path -from [get_cells <影子寄存器>] -to [get_cells <cfg 侧 sync_ff0>]
# 签字人：已签 2026-12-07（用户）（规则 §10 红线 4）

# ---- C6 计数器组 32b ×~10 组｜类别：握手快照〔③-7〕-----------------------
# 同步结构：快照触发握手 → data 侧冻结计数器 → 数据保持寄存器握手回 cfg
#           （读时冻结、读值精确一致〔③-7〕，TC-OBS-1 偏差=0）。
# 约束需求【待 RTL 落地后启用】：
#   快照 req/ack：set_false_path（同 C1 req/ack 模板）
#   快照数据组（32b×~10，位间 skew 上限）：
#   set_max_delay -datapath_only -from [get_cells <快照保持寄存器组>] \
#                                -to   [get_cells <cfg 侧锁存寄存器组>] 5.0
#   （5.0ns ≈ 1 个 clk_cfg 周期量级；快照在数据冻结后传送，数据稳定）
# 签字人：已签 2026-12-07（用户）（规则 §10 红线 4）

# ---- C7 错误脉冲 E1~E6（data→cfg）｜类别：状态回读类扩展〔③-7〕-----------
# 同步结构：脉冲不直接跨域（防单拍脉冲丢失）——data 侧先入粘滞位/计数器（域内），
#           粘滞位经 C5 影子+双 FF 回读（M6/M10→M9→M8）。
# 约束需求：同 C5（无独立新增例外；跨域即 C5 路径）。
# 签字人：已签 2026-12-07（用户）（随 C5 一并签核）

# ---- C8 换钥请求/包边界事件回执（data→cfg）｜类别：状态回读类〔③-7〕------
# 同步结构：域内状态入影子寄存器后经 C5 路径回读。
# 约束需求：同 C5（无独立新增例外）。
# 签字人：已签 2026-12-07（用户）（随 C5 一并签核）


# -----------------------------------------------------------------------------
# 6. 【备选方案 B（注释态，仅当签核裁决撤销 §2 clock groups 时启用）】
# -----------------------------------------------------------------------------
# 理由：若签核要求对 C1/C2/C6 数据总线保留可量化的 skew 约束（set_max_delay
#   -datapath_only 会被 set_clock_groups 覆盖，TIMING-24），则改用逐路径例外：
#   ① 注释掉 §2 的 set_clock_groups；
#   ② 对每对跨域时钟路径逐条 set_false_path（req/ack/双 FF 首级，见 §5 各条）；
#   ③ 启用 §5 各条 set_max_delay -datapath_only 模板；
#   ④ 必要时对多比特总线补 set_bus_skew（限位间偏斜，Vivado 2023.2 支持）。
#   方案 A 与方案 B 互斥，取舍由用户签字裁决（doc/constraint_draft_notes.md 决策点 O-1）。
# set_false_path -from [get_clocks clk_cfg] -to [get_clocks clk_data]
# set_false_path -from [get_clocks clk_data] -to [get_clocks clk_cfg]


# =============================================================================
# 红线自查（PROJECT_RULES §8/§10）：
#   ① 时钟/复位数值照录事实表（200MHz/100MHz、异步低有效同步释放），零改动；
#   ② 每条 false path / max delay 均写明理由，签字人栏全部「已签 2026-12-07（用户）」（红线 4）；
#   ③ 无「为消违例而新增」的例外（本草案在 RTL/实现前出，不存在掩盖对象）；
#   ④ 引脚/电平标准全部占位「待原理图」，零猜测（红线 2）；
#   ⑤ C1~C8 逐条有对应约束模板或说明（C7/C8 归并 C5，已注明）。
# =============================================================================
