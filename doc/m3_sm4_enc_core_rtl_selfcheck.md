# M3 `sm4_enc_core` RTL 自审清单（PROJECT_RULES §5.2：接口 / 位宽 / 复位 / CDC / 可综合性 + 命名维）

> 模块：`rtl/sm4_enc_core/sm4_enc_core.sv`（M3，单方向实例，每拍 4 块，N=4 流）；全局参数包：`rtl/sm4_gcm_pkg.sv`（未改动）。
> 依据：doc/microarch_v0.3.md §2 M3、§3.2/§3.3/§3.4；R-M2-1 裁决=选项 B 改 M3 适配真 BRAM〔D-2026-12-07-7〕
> （i_rk_data 表式接口 → 装载通道 + 读出缓存）；GB/T 32907-2016；tools/golden/vectors/sm4_block_kat_v0.txt（KAT 基准）；
> doc/naming_dictionary.md v1.2（D-2026-12-07-4/5/6/7）；M2↔M3 接口会签表与装载时序契约 T-L1~T-L7
> 见 doc/m2_sm4_key_exp_rtl_selfcheck.md §7。
> 编码规范：PROJECT_RULES §3/§4；风格基准 = M4 gcm_ctr（D-2026-12-07-3）。自审人：xiaoliu（RTL 设计），
> 日期：2026-12-07（**改后重出版**：D-2026-12-07-7 变更后六维复审，lint 实测前置〔lessons_learned 2026-12-07-2〕）。
> 结论标记：**通过** / 不通过（本次六维无不通过项）。

## 1. 接口维 —— **通过**

| 检查项 | 结论 |
|---|---|
| 端口命名：数据信号 i_/o_ 前缀、内部信号 w_ 前缀、时钟 clk_data、复位 rst_data_n〔规则 §3〕 | ✅ |
| 功能端口与微架构 v0.3 §2 M3 输入输出对应：`i_blk_data`(128b×4，单块语义按 lane 展开)、`i_blk_valid`、`i_sid`、`o_enc_blocks`(128b×4)、`o_blk_valid`、`o_sid` | ✅ 全部具备 |
| 接口对齐 M4 的 4 块/拍调度：`i_blk_adv` 推进（1 拍=4 块）、`o_enc_blocks` 4×128b、`i_blk_valid`/`o_enc_valid` 4b 掩码，块布局与 M4 `o_ctr_blocks` 一致（[0*128 +: 128]=块 0，低块在低位） | ✅ |
| key-mux 轮密钥接口〔D-2026-12-07-7 改后〕：**装载通道** `i_rk_load_valid/i_rk_load_sid/i_rk_load_bank/i_rk_load_addr/i_rk_load_data` + `o_rk_load_ready`（字自描述 valid/ready 握手）+ **活跃 bank 号** `i_rk_bank_sel`；本地**读出缓存** `w_rk_cache[2][4][32]`（=原 `i_rk_data` 表式读口替身，读出口 `w_rk_table` 布局 `[(k*STREAM_NUM+sid)*RK_W +: RK_W]=RK[k]` 逐位一致）；每级按流转 sid 4:1 选通、4 lane 共用〔§3.3〕，key-mux 每拍全选通结构不变 | ✅（会签表 M2 自审 §7） |
| J0 空闲槽注入接口预留（R-6 方案①）：`i_j0_data/i_j0_valid/i_j0_sid` 插槽 + `o_j0_enc/o_j0_valid/o_j0_sid` 回收（E_K(J0) 供 M5 Tag 掩码项） | ✅ 仅接口与直通流水，调度器在 M6（不属本模块） |
| valid 类输出产生不依赖输入推进信号的组合逻辑〔规则 §4.5〕 | ✅ 均为末级流水寄存器译码/重排布线 |
| 接口契约已注释固化：数据接收= i_blk_adv && i_blk_valid!=0；J0 占非数据拍（同拍数据优先、J0 顺延、M6 保持 i_j0_valid）；延迟 33 拍（捕获 1+轮 32）；轮密钥读出缓存包内稳定（装载时序契约 T-L1~T-L7，M2 自审 §7 固化） | ✅ |
| 未触碰任何已冻结顶层/协议接口（核内部件，ICD §1/§2 顶层清单零增删） | ✅ |

## 2. 位宽维 —— **通过**

| 检查项 | 结论 |
|---|---|
| 块=128b〔标准〕、轮密钥=32b〔标准〕、SID=2b〔U-4 已签〕、每拍 4 块=512b〔答 3.1〕 | ✅ 与 ICD §3/微架构逐位一致 |
| i_blk_data/o_enc_blocks=4×128b=512b；装载通道：data=32b、addr=5b（0..31）、sid=2b、bank=1b、ready=1b、i_rk_bank_sel=4b；读出缓存 2×4×32×32b=8k FF（估算），读出口 w_rk_table=4096b 索引上界核算 (31*4+3)*32+31=4095，无截断 | ✅ |
| 参数显式：STREAM_NUM=4、SID_W=2、BLK_W=128、RK_W=32、RK_NUM=32 | ✅ |
| 全部端口/信号位宽显式声明，无依赖默认 1 位〔规则 §4.1〕 | ✅ |
| 块内字布局显式：[127:96]=X0、[95:64]=X1、[63:32]=X2、[31:0]=X3（注释固化） | ✅ |

## 3. 复位维 —— **通过**

| 检查项 | 结论 |
|---|---|
| 复位样式：`always_ff @(posedge clk_data or negedge rst_data_n)` 异步断言；同步释放在 M1/M9 复位派生点完成〔答 3.4/②-12〕 | ✅ 与 M4 基线一致 |
| 复位清零覆盖全部流水寄存：w_enc_blk/w_enc_valid/w_enc_sid/w_enc_j0 级 0..RK_NUM 全清 0（33 级×(512+4+2+1)b） | ✅ 单一 always_ff 内 for 循环全覆盖 |
| 无状态机（纯流水〔微架构 §2 M3〕），无跨包残留：复位后流水全空（valid 全 0），「在途数据不出现于输出」〔R3.4〕 | ✅ |
| 轮密钥读出缓存 w_rk_cache 不复位〔T-L6〕：复位后内容无效，消费侧以 M2 o_rk_valid/KEY_VALID 门控〔ICD §7.2 CTX_CTRL〕；复位后首包前须完成换钥装载（与改前 i_rk_data 语义一致） | ✅ 行为说明固化 |

## 4. CDC 维 —— **通过**

| 检查项 | 结论 |
|---|---|
| 本模块单时钟域 clk_data，一个 always 块只描述同一时钟域〔规则 §4.6〕 | ✅ |
| 全部输入（i_rk_load_*/i_rk_bank_sel/i_blk_*/i_j0_*）均为 clk_data 域信号（装载通道/活跃 bank 号来自 M2、i_blk_* 来自 M4/M6、i_j0_* 来自 M6/M4，皆 clk_data 域）；无直接采样 clk_cfg 域信号、无组合逻辑跨时钟域〔规则 §4.2/§4.4〕 | ✅ |
| 复位跨域按分域派生 rst_data_n（异步断言+同步释放）〔§5 复位跨域条目〕 | ✅ |

## 5. 可综合性维 —— **通过**

| 检查项 | 结论 |
|---|---|
| 禁原语例化〔②-13〕；无 $display/#delay/系统任务/不可综合语句〔规则 §4.9〕 | ✅ |
| 时序逻辑 always_ff + 非阻塞；组合逻辑 always_comb 全赋值（输出级整块赋值、generate 内每级整块赋值），无锁存〔规则 §4.7〕 | ✅ |
| 无状态机 → 无 ST_ 常量（符合微架构「状态机：无」）；case 型 S 盒函数 256 项全覆盖 + default 兜底（不可达），行为级 ROM 推断〔微架构 §2 M3〕 | ✅ |
| 时序结构按微架构 §3：32 级寄存切割，单级组合路径=4×S 盒（2~3 级 LUT6）→ L（XOR 网 2 层）→ ⊕轮密钥 + 每级 1 个 128b 4:1 key-mux，**无跨级组合超长路径**；输出字序反转为纯布线 | ✅ |
| 资源形态：512 个 8b S 盒 ROM（4 lane×4×32 级）、L XOR 网、每级 128b 4:1 mux×32（§3.3 口径 ≈8k LUT/方向，估算）；流水寄存 33 级×(512+7)b/方向 ≈17k FF（估算）；**轮密钥读出缓存 2×4×32×32b=8k FF/实例（估算）**〔D-2026-12-07-7〕，4:1 key-mux 每拍全选通要求多读口、只能寄存器缓存（BRAM 单/双口无法 128 读），M2 侧存储入 BRAM 后本缓存为必要读口代价 | ✅（预估，资源影响已提请小涛复核，见 M2 自审 R-M2-9） |
| 读出缓存/装载写口为 always_ff 行为级寄存器缓存（禁原语〔②-13〕）；`o_rk_load_ready` 恒 1 常量驱动（预留反压口）；w_rk_table 装配 generate+assign | ✅ |
| vlogan 编译证据：`vlogan -full64 -sverilog -timescale=1ns/1ps -work lib_rtl`（10.10.30.100，VCS V-2023.12-SP1），VLOGAN_EXIT=0、**error=0、RTL warning=0**（仅 1 条环境级 Warning：LNX_OS_VERUN，与 RTL 无关）；日志：服务器 `sim/vlogan_m3/vlogan_m3.log`（脚本 scripts/remote_vlogan_check_m3.py，D-2026-12-07-7 改后重跑） | ✅ |
| **可综合性维引用 lint 报告编号**〔lessons_learned 2026-12-07-2 前置〕：LINT-M3-2026-12-07（sim/lint_m3/lint_m3.log）——UNDRIVEN=0、UNUSED=0、**0 警告**（原 WIDTH 观察项已修复，R-M2-4 关闭） | ✅ **PASS** |

## 6. 命名维（对照 doc/naming_dictionary.md 逐项）—— **通过**

| 检查项（对象 → 命名） | 词典依据 | 结论 |
|---|---|---|
| 模块名 sm4_enc_core | §2 模块命名表 M3 | ✅ |
| 时钟/复位 clk_data / rst_data_n | §3 前缀表 | ✅ |
| 端口前缀 i_/o_、内部 w_ | §3 前缀表 | ✅ |
| 成组信号前缀对齐：i_j0_data/i_j0_valid/i_j0_sid、o_j0_enc/o_j0_valid/o_j0_sid、i_blk_adv/i_blk_data/i_blk_valid、w_enc_blk/w_enc_valid/w_enc_sid/w_enc_j0 | §1 总则 2（成组对齐，仿 M4 i_iv_*） | ✅ |
| 「有效」一律全拼 valid（i_blk_valid/o_enc_valid/o_blk_valid/w_enc_valid/i_j0_valid/o_j0_valid），无 vld | §4 词根表（valid 全拼） | ✅ |
| 选通结果命名全拼 select（w_rk_select）；bank 选通名 `o_rk_bank_sel`/`w_bank_sel`（sel=select 词根，追加行 4 入表〔D-2026-12-07-7〕追认），无 mux 缩写 | §1 总则 3（表外缩写禁用）、§4 追加行 4 | ✅ |
| 词根全部表内：sm4/enc/blk/rk/sid/j0/adv/valid/key/ready/load/sel + 追加行 sbox/lmat/xreg（sm4_sbox/sm4_lmat/w_xreg0..3/w_rk_select/w_enc_*/i_rk_load_*/o_rk_load_ready/w_rk_cache/w_rk_table） | §4 词根表 + §4 追加行 1~4 | ✅ |
| 参数大写「对象_属性」：STREAM_NUM/SID_W/BLK_W/RK_W/RK_NUM | §3（大写 localparam）、§5 示例 | ✅（STREAM_NUM 沿用 sm4_gcm_pkg/M4 基线既有名；num 见词根增补建议） |
| 无单/双字母无语义名（S 盒函数入参 i_sbox_data、L 入参 i_lmat_data、generate 块标 pipeline_stage、循环变量 reset_stage/flow_stage/lane 均为表内词根或全拼词） | §6 禁用项 1 | ✅ |
| 无拼音、无驼峰混拼（标识符全小写下划线；常量/参数全大写） | §6 禁用项 3 | ✅ |
| 同对象单一写法（blk 不混 block、rk 不混 round_key、valid 不混 vld） | §6 禁用项 4 | ✅ |

### 6.1 词根增补建议（建议入表，未擅自使用表外缩写）

| 建议词根 | 含义 | 使用处 | 说明 |
|---|---|---|---|
| num | 数量/级数 | RK_NUM；既有 STREAM_NUM（sm4_gcm_pkg/M4 基线） | 本次沿用 M4 基线写法保持一致（总则 2）；若经理裁定不入表，则 RK_NUM→RK_CNT、STREAM_NUM→STREAM_CNT 需统一改名（涉 pkg 冻结件，须经理统一处理，见 6.2） |
| lane | 每拍 4 块并行通道 | 循环变量 lane、RTL 注释 | 全拼词非缩写，建议入表明确语义 |
| stage | 流水级/轮级 | 循环变量 reset_stage/flow_stage、块标 pipeline_stage | 全拼词非缩写，建议入表明确语义 |

### 6.2 命名勘误候选（M4 基线/pkg 与词典差异，**未改 M4**，交经理统一处理）

| 位置 | 现名 | 问题 | 建议 |
|---|---|---|---|
| rtl/gcm_ctr/gcm_ctr.sv | `integer idx` | 「idx」表外缩写〔词典 §4/§6-2〕 | 统一改为全拼（如 reset_index）或补录 idx |
| rtl/sm4_gcm_pkg.sv | `AAD_LEN_W`/`MAX_AAD_BYTES` | 「aad」表外缩写 | 补录 aad（AAD 标准术语）或统一改名 |
| rtl/sm4_gcm_pkg.sv | `ADDR_*`/`CFG_ADDR_W` | 「addr」表外缩写 | 补录 addr（地址，通用缩写） |
| rtl/sm4_gcm_pkg.sv | `TUSER_W` | 「tuser」表外（AXI-S 协议标准信号名） | 补录为协议专有名 |
| rtl/sm4_gcm_pkg.sv | `STREAM_NUM` | 「num」表外缩写（同 6.1） | 与 RK_NUM 一并裁决 |

## 附 A：SM4 算法数值核对记录（GB/T 32907-2016，KAT 交叉核对）

**方法**：以将写入 RTL 的 S 盒表 + 标准 FK/CK 构造参考模型（离线计算），与 `tools/golden/vectors/sm4_block_kat_v0.txt`（GB32907-A1/A.2）比对：

| 核对项 | 结果 | 证据 |
|---|---|---|
| S 盒 256 项完整性 | ✅ 256 项、值域 0..255 无重复（双射） | 参考模型自检：unique=256 |
| FK = A3B1BAC6/56AA3350/677D9197/B27022DC（标准） | ✅ | 用于密钥扩展，RK 全对反证 FK 正确 |
| CK[0]=00070e15、CK[31]=646b7279（标准通项 CK[i]=(4i+k)*7 mod 256） | ✅ | 参考模型生成与标准附录一致 |
| **密钥扩展 32 轮密钥 RK[0..31] vs KAT RK** | ✅ **32/32 逐项全对**（RK[0]=f12186f9 … RK[31]=9124a012） | 直接反证 S 盒 + T′(L′) + FK/CK 数值全部正确 |
| **单次加密（ITER=1）KAT**：KEY=PT=0123456789abcdeffedcba9876543210 → CT | ✅ 计算值 = 681edf34d206965e86b3e94f536e4246 = KAT | 反证 L 变换（rotl 2/10/18/24）、32 轮 F、输出字序反转 (X35..X32) 正确 |
| 迭代基准（ITER=1000000）A.2 CT=595298c7…3f66 | 留 M2/M3 联合回归（需 M2 密钥扩展配合，本阶段不单模块验） | 移交项 |

**轮密钥与 KAT RK 对应关系**（RTL 注释同步固化，D-2026-12-07-7 改后）：
读出缓存 `w_rk_cache[bank][sid][k] = RK[k]`（k=0..31 = KAT RK 列表第 k+1 项，装载地址=下标保序）；
读出口 `w_rk_table[(k*STREAM_NUM + sid)*RK_W +: RK_W] = 活跃 bank RK[k]`（=原 i_rk_data 布局逐位一致）；
第 stage 级（1..32）使用 RK[stage-1]；解密方向由装载地址倒序实现（集成侧对 i_rk_load_addr 按位取反
=31-addr，即微架构「M6/M4 轮密钥地址倒序」口径），数据通路不变〔微架构 §2 M3〕。

## 附 B：与 M4 基线风格对照（D-2026-12-07-3）

| 项 | M4 gcm_ctr | M3 sm4_enc_core | 一致 |
|---|---|---|---|
| 文件头（依据/功能/时钟复位/跨域/接口契约分节） | 有 | 有 | ✅ |
| 参数写法（parameter int + 行尾注释） | 有 | 有 | ✅ |
| 常量 localparam 大写 + 注释 | 有 | 有（本模块无状态机，无 ST_ 常量，注明缘由） | ✅ |
| 复位样式（异步低有效 + 统一清零） | 有 | 有 | ✅ |
| 每拍 4 块位宽写法 4*BLK_W | 有 | 有 | ✅ |

## 遗留/移交项（非本模块职责）

1. E_K(J0) 空闲槽调度器（R-6 方案①回收标签逻辑）在 M6 调度侧实现，M3 只提供 i_j0_*/o_j0_* 插槽接口；
2. 轮密钥存储与供给（U-C BRAM 方案，D-2026-12-07-7 严格执行）：M2 真 BRAM 简单双口 + 装载通道；装载时序/稳定性契约 T-L1~T-L7 由 M2↔M3 会签固化（M2 自审 §7），本模块契约：缓存包内稳定、key-mux 结构不变；
3. 解密方向 rk 倒序：装载地址倒序实现（集成侧对 i_rk_load_addr 按位取反=31-addr，微架构「M6/M4 轮密钥地址倒序」口径），解密实例化同一模块零改动；
4. S 盒/lmat 函数暂置模块内；M2 密钥扩展同样需要 S 盒，届时可上提 sm4_gcm_pkg（留 M2 阶段裁决，不动已冻结 pkg）；
5. 资源/时序预估（≈8k LUT/方向 key-mux、17k FF/方向流水 + 8k FF/实例读出缓存，估算）由小涛实现门复核（含 R-3 资源增量与 R-M2-9 缓存 FF 影响）；
6. 单元验证（KAT 驱动 tb）由验证侧（小孙）按验证计划实施，本阶段不写 TB；迭代 KAT（A.2）在 M2+M3 联合回归覆盖。

## 补录：verilator lint 实测记录（DEF-2026-12-07-1；D-2026-12-07-7 改后重跑，2026-12-07）

- 命令：`verilator --lint-only -sv -Wall --top-module sm4_enc_core ../rtl/sm4_enc_core/sm4_enc_core.sv`（10.10.30.100）
- 产物：sim/lint_m3/lint_m3.log（脚本 scripts/remote_vlogan_check_m2.py）
- 结果：**UNDRIVEN=0、UNUSED=0、0 警告、exit 0**（判据 PASS）。原 1×WIDTH 观察项
  （索引表达式 `w_enc_sid` 2b 参与 32b 加法）已随 D-2026-12-07-7 key-mux 改造显式位宽化
  （`int'()` 转换）修复，**R-M2-4 关闭**。
- M3 自审「可综合性」维引用本记录（LINT-M3-2026-12-07），按 DEF-2026-12-07-1/lessons_learned
  2026-12-07-2 以 lint 实测为前置门禁。
- 遗留项 4 裁决回填（M2 阶段）：sm4_gcm_pkg 为冻结件（红线零触碰），S 盒/lmat 不上提，M2 以模块内局部函数
  同模式复用（sm4_key_exp.sm4_sbox 与本模块表同源）；上提留 pkg 变更窗口统一裁决。
- M2↔M3 接口会签已随 D-2026-12-07-7 重出（逐信号对照表 + 装载时序契约 T-L1~T-L7，见
  doc/m2_sm4_key_exp_rtl_selfcheck.md §7）：装载通道字自描述握手、bank 翻转 1 拍原子生效
  与改前 o_rk_data 逐拍一致；包内稳定性由 M2/M3 双侧「只写非活跃 bank」+ 包边界翻转保证（②-6）。
- KAT 模型级核对改后重跑：RK 32/32 PASS 不回退、加密交叉反证 PASS（tools/golden/selfcheck/
  m2_kat_rk_check_log.txt）；RTL 级 KAT 仿真回归由小孙按新会签表适配 TB 后重跑（R-M2-8）。
