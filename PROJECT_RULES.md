# {PROJECT} FPGA 项目规则（AI 协作版）

## 0 适用范围与优先级
1. 本规则约束本工程的 RTL、测试平台、约束、脚本与文档。
2. 冲突优先级：已签字的需求卡与验收矩阵 > 本规则 > 工具默认行为 > AI 建议。
3. 规则变更必须修改本文件并提交，只在对话里说过的约定无效。

## 1 项目事实表（开工前由人填写一次）【已填写并经用户确认：2026-12-04】
- 工程名：SM4_GCM
- DUT 顶层模块：sm4_gcm_top（TB 由 make run TB={name} 显式指定，默认取 regression.list 首条）
- 器件与速度等级：xcu250-figd2104-2L-e（暂定；来源：用户答 ③-1；采购清单定版后复核，变更走变更登记）
- 时钟域：数据域 clk_data 200MHz；配置域 clk_cfg 100MHz；两域异步、无固定相位关系（来源：需求卡答 3.1/3.5 + ③-7 CDC 裁决）
- 复位：异步低有效，同步释放；含软复位（全核、同步释放）（来源：需求卡答 3.4 + ②-12）
- 仿真服务器：10.10.30.100（SSH 登录，VCS + Verdi 装在该服务器；凭据记于 doc/server_access.md）
- 服务器工程绝对路径：/home/songwenlong/work/SM4_GCM
- 仿真器：VCS + Verdi；综合器：Vivado 2023.2
- 需求卡：doc/SM4-GCM_需求卡_v0.1.md（已签字冻结 2026-12-04）；验收矩阵：doc/verification_matrix.md（已签字冻结 2026-12-04）
- 规则：以上字段未填完，禁止开始写 RTL。AI 不得自行猜测或填充任何一项。（本表 2026-12-04 由用户确认填写完毕；后续变更走变更登记 doc/decision_log.md）

## 2 目录结构（固定，不随人变动）
{PROJECT}/
  rtl/          可综合 RTL，按子模块分目录
  tb/unit/      单元测试，命名 tb_unit_{feature}.sv
  tb/feature/   跨模块功能测试
  tb/top/       系统级测试
  sim/          全部仿真产物与脚本，禁止写到其他目录
  constr/       引脚约束与时序约束
  doc/          需求手册、模块设计手册、决策记录、踩坑记录
  scripts/      编译、回归、检查脚本
- 仿真产物只能出现在 sim/；rtl/ 只放可综合代码。

## 3 命名规范
- 文件：模块名小写下划线，一个文件一个模块；测试平台以 tb_ 开头。
- 信号：方向前缀 i_ / o_ / w_，时钟 clk_{域}，复位 rst_{域}_n。
- 状态机：状态常量前缀 ST_，必须有时钟同步的状态寄存器与 default 分支。
- 参数：localparam 大写；全局宏集中放在 sm4_gcm_pkg.sv。
- 命名总则（2026-12-07 用户增补）：**模块与信号命名必须风格一致且直观**——模块名用功能语义词（全拼或通用缩写）；信号名=「对象_属性/动作」小写下划线结构，望文生义；同类信号成组对齐前缀（如 i_iv_*、o_ctr_*）；缩写只允许 doc/naming_dictionary.md 词根表内的词，表外缩写先入表再使用；禁止单字母、无语义缩写、风格混杂（同一对象不得时而全拼时而缩写）。

## 4 编码规范
1. 位宽显式声明，禁止依赖默认 1 位。
2. 复位同步释放；异步输入至少两级同步后才能使用。
3. 状态机必须有 default 分支；case 覆盖全部编码状态。
4. 跨时钟域信号只在接收域同步后使用，禁止组合逻辑跨时钟域。
5. 握手接口：valid 的产生不依赖 ready；ready 可反压但不得吞数据。
6. 同一个 always 块只描述同一个时钟域。
7. 时序逻辑用 always_ff 与非阻塞赋值，组合逻辑用 always_comb 且赋值完整，禁止锁存器。
8. 双向口用三态（输出低或高阻）。
9. RTL 中禁止仿真延迟、系统任务与不可综合语句。

## 5 AI 协作流程
1. 每次生成前先读本文件的「工程事实表」与 doc/ 下的需求卡。
2. 一次只生成一个模块；生成后先列自审清单（接口、位宽、复位、CDC、可综合性），再交人工审阅。
3. AI 不得自行修改时钟、复位、接口协议与地址映射；需要变更时先提出，由人决定。
4. 所有提示词模板写入 doc/prompts.md 并纳入版本管理，不接受口头临时输入。

## 6 仿真架构（与 10.10.30.100 服务器仿真架构一致）
- 目录：所有仿真脚本与产物只在 sim/；filelist 按 lib → ip → rtl → tb 四层组织（缺层跳过并并入相邻层），路径相对 sim/ 用 ../ 前缀；sim/synopsys_sim.setup 把逻辑库映射到 vcs_work/ 下同名目录。
- 逻辑库以两库为主：{LIB_RTL}（RTL 与库/公共包）、{LIB_TB}（TB 与公共子集），各一条 vlogan -work，不许把 TB 与 RTL 合到同一库；器件库与 IP 若单列，可加 {LIB_DEV}/{LIB_IP} 层，缺则并入 {LIB_RTL}。
- 编译三阶段：run_analysis（vlogan）→ run_elaboration（vcs -top $(TB)）→ run_simulation（simv -ucli -i vcs_work/dump_fsdb_$(TB).tcl +fsdb+delta）；选项含 -full64 -sverilog -timescale、-kdb、-debug_access+r 与完整 -LDFLAGS；+define/* 只在 vlogan 侧给。
- TB 分析默认按 TB：RTL 与公共包一次进 {LIB_RTL}，各 TB 的公共子集（tb/common/* 与非 tb_ 辅助文件）加单个 TB 源逐一进 {LIB_TB}，防止公共 .svh 头文件跨 TB 泄漏；无 include-once 冲突时可令 TB_MODE=whole 整表分析。
- FSDB 转储用静态模板 {FSDB_TCL}：以 @FSDB@ / @TOP@ 为占位，Makefile 用 sed 注入生成 vcs_work/dump_fsdb_$(TB).tcl，UCLI 运行时落 waves/$(TB).fsdb；刻意不设 +define+DUMP_FSDB，避免 TB 侧宏与 UCLI 重复转储同一文件。
- 产物隔离：vcs_work/ 放库、可执行、日志、vdb 与报告，waves/ 放 FSDB，不污染 sim/ 根目录。
- 日常只提供三个命令：make run / make clean / make open_verdi（{WAVE_ALIAS} 即 open_verdi）；run 是串联入口，其余阶段（run_analysis / run_elaboration / run_simulation / tcl 生成 / unit / regression / lint / coverage / coverage_all / verdi）可按需单独调用。
- 测试平台由 make run TB={name} 显式指定，默认取 {REG_LIST} 首条；TOP= 为兼容旧写法保留。顶层与用例集不靠硬编码路径猜测。
- PASS 标记统一为 {PASS_MARK}；run 内部逐用例判定，任一失败末尾必须非零退出。
- 静态检查优先 verilator、svlint 兜底，两者皆无则跳过并提示，不用 || true 吞掉真实报错。
- 覆盖率用 {COVER_METRIC} 收集；urg -dir 必须同时给设计 vdb（simv_{TB}.vdb）与测试 vdb（cov_{TB}.vdb），缺一为空报告；行、条件、状态机跳转 100% 的门禁按验收矩阵人工核对，Makefile 只提供证据。
- 占位符映射（VCS+Verdi 实例）：{LIB_RTL}=lib_rtl，{LIB_TB}=lib_tb（可选 {LIB_DEV}=lib_lib、{LIB_IP}=lib_ip），{FSDB_TCL}=dump_fsdb_vcs.tcl，{WAVE_ALIAS}=open_verdi，{REG_LIST}=sim/regression.list，{PASS_MARK}=TB_RESULT: PASS 或 ALL TESTS PASSED，{COVER_METRIC}=-cm line+cond+branch+fsm+tgl（2026-12-04 修订：补 branch，与验收矩阵 ③-10「行/分支/条件」对应）。

## 修订记录
| 日期 | 修订内容 | 批准人 |
|---|---|---|
| 2026-12-04 | §6 {COVER_METRIC} 由 `-cm line+cond+fsm+tgl` 改为 `-cm line+cond+branch+fsm+tgl`（补 branch） | 用户（对话拍板，登记于 doc/decision_log.md D-2026-12-04-2） |
| 2026-12-07 | §3 增补命名总则（模块与信号命名风格一致且直观，配套 doc/naming_dictionary.md） | 用户（对话拍板，登记于 doc/decision_log.md D-2026-12-07-4） |

> 附：§6「行、条件、状态机跳转 100% 的门禁按验收矩阵人工核对」的语义裁定（2026-12-04，用户拍板）：其中「100%」指**门禁逐条人工核对的覆盖率**（全部门禁均须核对），门禁数值以已签字验收矩阵为准（行/分支/条件三项均 ≥90%，未达标书面风险放行）。规则原文不改，本注记为解释性记录。

## 7 测试规范
1. 三层测试：unit 覆盖单模块，feature 覆盖跨模块功能，top 覆盖系统。
2. 自检测试平台：每个用例打印 PASS 或 FAIL 与错误计数，失败时给出第一个不匹配位置。
3. 期望值只能来自需求卡、真实报文或独立参考模型，禁止读取 DUT 内部信号生成期望。
4. 大延迟用 repeat 循环实现，禁止单个超时延超过仿真器上限。
5. 回归门禁：任何 RTL 改动必须跑完整 make run（含 unit/features 回归）并保存日志，禁止只跑出错的用例。

## 8 约束规范
- 时钟、引脚、电平标准只能来自原理图与数据手册。
- 多时钟需定义 clock group 与异步例外；每条 false path 或 max delay 必须写明理由与签字人。
- 禁止靠新增时序例外让违例消失。

## 9 文档规范
- doc/ 下必须维护需求手册、模块设计手册、决策记录与踩坑记录。
- 踩坑记录格式：现象 / 根因 / 规避 / 复发检查项。
- 交付前核对需求卡、验收矩阵、待确认清单三份签字文件是否齐全。

## 10 交付红线（不可由 AI 决定）
1. 需求与验收标准。
2. 引脚号、电平标准、器件型号。
3. 时钟域划分与地址映射。
4. 时序例外。
5. 上板结论。
