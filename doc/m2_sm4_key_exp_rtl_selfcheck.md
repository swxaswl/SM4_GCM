# M2 `sm4_key_exp` RTL 自审清单（六维）+ SM4 数值核对附录

> 模块：rtl/sm4_key_exp/sm4_key_exp.sv（M2：SM4 密钥扩展与轮密钥存储/供给，全核共享 1 套，N=4 流）
> 依据：doc/microarch_v0.3.md §2 M2（U-C〔D-2026-12-07-1〕、双缓冲 bank〔②-6〕）；GB/T 32907-2016；
> rtl/sm4_enc_core/sm4_enc_core.sv 头注释 i_rk_data 契约（M2/M3 会签基准）；寄存器契约 D-2026-12-07-1；
> doc/naming_dictionary.md v1.1（追加行 1/2，D-2026-12-07-4/5）；DEF-2026-12-07-1（lint 实测前置）。
> 自审日期：2026-12-07；自审人：小刘（RTL）。
> 证据文件：sim/vlogan_m2/vlogan_m2.log、sim/lint_m2/lint_m2.log、sim/lint_m3/lint_m3.log（10.10.30.100）、
> tools/golden/selfcheck/m2_kat_rk_check_log.txt、scripts/remote_vlogan_check_m2.py、scripts/m2_kat_rk_check.py。

---

## 1. 维度①：接口（含 M2↔M3 接口会签逐信号对照表）

| 检查项 | 结论 |
|---|---|
| 端口命名：i_/o_ 前缀、内部 w_ 前缀、clk_data、rst_data_n〔规则 §3〕 | ✅ |
| 功能端口与微架构 §2 M2 输入输出对应：`i_key_in/i_key_load/o_key_ack`（本版命名 `i_key_data/i_key_wr/o_key_ack`，C1 握手语义不变，见下注）、w_rk_wdata/w_rk_waddr/w_rk_we（内部写口，本版 32b/行口径见 R-M2-2）、w_h_we/w_h_wdata（预留 `o_h_we/o_h_wdata`，恒 0，见 R-M2-3） | ✅ 全部具备（微架构 I/O 行为示意名，落地命名对照词典） |
| 装载接口只定义不实现 M8/M9（寄存器契约 D-2026-12-07-1） | ✅ i_key_* 装载口 + req/ack 握手，寄存器/装载通路在 M8/M9 |
| 轮密钥表输出 o_rk_data 与 M3 i_rk_data 布局逐位一致（RK_NUM×STREAM_NUM×RK_W=4096b） | ✅ 见 §7 会签表 |
| valid 类输出不依赖输入推进信号的组合逻辑〔规则 §4.5〕 | ✅ o_rk_valid/o_key_ack 均为寄存器输出 |
| 接口契约注释固化：C1 握手（M9 保持 req 至 ack、ack=1 拍脉冲）、包内稳定、包边界生效时序 | ✅ 头注释固化 |
| 未触碰已冻结顶层/协议接口（ICD §1/§2 零增删；pkg/寄存器映射零触碰） | ✅ |

注：微架构 I/O 行的 `i_key_in`/`i_key_load` 为示意名；本版按词典「对象_属性」落地为 `i_key_data`/`i_key_wr`（wr=写/装载动作词根已入表），语义=寄存器契约 C1「req/ack 握手 + 数据保持」，与 M8/M9 装载通路对齐。

## 2. 维度②：位宽

| 检查项 | 结论 |
|---|---|
| 密钥=128b〔答 1.5〕、块=128b〔标准〕、轮密钥=32b〔标准〕、SID=2b〔U-4 已签〕、轮数=32〔标准〕 | ✅ 与 ICD/微架构逐位一致 |
| o_rk_data=32×4×32=4096b，索引上界核算 (31*4+3)*32+31=4095，无截断 | ✅ |
| 参数显式：STREAM_NUM=4、SID_W=2、KEY_W=128、BLK_W=128、RK_W=32、RK_NUM=32 | ✅ |
| 全部端口/信号位宽显式声明，无依赖默认 1 位〔规则 §4.1〕 | ✅ |
| 迭代计数 w_exp_cnt=5b（0..31）与 w_rk_waddr=5b（32 项）核算一致 | ✅ |
| K 字布局显式：i_key_data[127:96]=MK0 … [31:0]=MK3（大端字序，与 KAT KEY 串一致，注释固化） | ✅ |

## 3. 维度③：复位

| 检查项 | 结论 |
|---|---|
| 复位样式 `always_ff @(posedge clk_data or negedge rst_data_n)` 异步断言、同步释放在 M1/M9〔答 3.4/②-12〕 | ✅ 与 M4/M3 基线一致 |
| 复位清零覆盖：w_state/w_sid/w_key_w0..3/w_exp_cnt/w_rk_valid_r/o_key_ack/o_h_we/o_h_wdata/w_bank_sel[0..3] 全清 | ✅ |
| 轮密钥存储阵列 w_rk_bank 不复位（复位后 o_rk_valid=0 表示轮密钥无效〔微架构 异常路径〕；不复位利于 RAM/寄存器推断，内容由装载流程重建） | ✅ 行为说明固化 |
| 复位不破坏在途握手：复位后 FSM=ST_KEY_IDLE、o_key_ack=0，M9 侧 req 状态由 M9 复位归位（M9 自审项），本模块无悬挂应答 | ✅ |
| 复位后无「假有效」：o_rk_valid 全 0，M3 侧消费须以 KEY_VALID 门控（ICD §7.2 CTX_CTRL，草表待签〔③-8〕） | ✅ |

## 4. 维度④：CDC/RDC（跨时钟域/复位域）

| 检查项 | 结论 |
|---|---|
| 本模块单时钟域 clk_data，一个 always 块只描述同一时钟域〔规则 §4.6〕 | ✅ |
| i_key_* 为 M9 握手落地后的 clk_data 域信号〔③-7 C1：cfg 写满→req 翻转→data 侧双 FF 采样→锁存→ack 回程双 FF〕，本模块内无跨域〔规则 §4.2/§4.4〕 | ✅ |
| i_ctx_idle 来自 M6（clk_data 域），无跨域 | ✅ |
| 复位跨域按分域派生 rst_data_n（异步断言+同步释放，释放点 M1/M9）〔§5 复位跨域条目〕 | ✅ |
| CDC/RDC 约束需求输出：C1 握手对的 req/ack 各 set_false_path 或 set_max_delay 1 周期 -datapath_only、数据总线 set_max_delay -datapath_only（数据保持期稳定）〔微架构 §5 C1〕——本模块为落点侧，约束落 M1 集成 XDC（constr 清单留小涛） | ✅ 需求已列 |

## 5. 维度⑤：可综合性/编码规范 + lint 实测结果（M2+M3 补漏）

**lint 实测结果（M2+M3 补漏，DEF-2026-12-07-1 前置门禁）**：

| 对象 | 命令 | 产物 | 结果 | 判据（UNDRIVEN=0/UNUSED=0） |
|---|---|---|---|---|
| M2 sm4_key_exp | `verilator --lint-only -sv -Wall --top-module sm4_key_exp`（10.10.30.100） | sim/lint_m2/lint_m2.log | 0 警告（日志为空）、exit 0 | ✅ UNDRIVEN=0、UNUSED=0，**PASS** |
| M3 sm4_enc_core（补漏） | `verilator --lint-only -sv -Wall --top-module sm4_enc_core`（同上） | sim/lint_m3/lint_m3.log | 1×WIDTH 警告（414 行索引表达式 `w_enc_sid` 2b 参与 32b 加法，建议显式位宽转换）、exit 1 | ✅ UNDRIVEN=0、UNUSED=0，**判据 PASS**；WIDTH 观察项记录（红线不改 M3，非门禁项，见 R-M2-4） |

| 检查项 | 结论 |
|---|---|
| vlogan 编译：`vlogan -full64 -sverilog -timescale=1ns/1ps -work lib_rtl`（pkg+sm4_key_exp），VLOGAN_EXIT=0、error=0（1 条 warning 为 VCS 平台 banner LNX_OS_VERUN，非 RTL） | ✅ 证据 sim/vlogan_m2/vlogan_m2.log〔D-2026-12-07-2〕 |
| **可综合性维引用 lint 报告编号**：LINT-M2-2026-12-07（sim/lint_m2/lint_m2.log）——无 UNDRIVEN/UNUSED/其他警告 | ✅ **PASS**（DEF-2026-12-07-1 要求：不以目检+编译代替 lint 实测） |
| 禁原语例化〔②-13〕；轮密钥存储/双缓冲 bank 为 always_ff/assign 行为级推断，S 盒 case 行为级 ROM 推断 | ✅ |
| 无 $display/#delay/initial/不可综合语句〔规则 §4.9〕；函数全部 automatic、无静态变量 | ✅ |
| 状态机三态完备：ST_KEY_IDLE/ST_KEY_EXPAND/ST_KEY_COMMIT + default 兜底回 IDLE | ✅ |
| 无锁存：组合 always_comb 全赋值；时序 always_ff 全分支赋值（o_key_ack 默认 0 语义） | ✅ verilator -Wall 无 LATCH 警告 |

## 6. 维度⑥：命名维（对照词典 v1.1）

| 检查项 | 结论 |
|---|---|
| 词根对照（v1.1 追加行 1/2）：sm4/sbox/lmat/fk/ck/key/rk/ctx/sid/wr/ack/req/valid/cnt/num/lane/stage/idx/addr/w_/i_/o_/ST_ 前缀 | ✅ 全部在表内，用法与 M4/M3 基线一致 |
| 无单/双字母无语义名、无拼音、无驼峰混拼、同对象无多种写法〔词典 §6〕 | ✅（函数局部变量 w_ck_idx 等亦符合 w_ 前缀） |
| **词典外词根（须入表再使用，本模块沿用微架构原文名保集成一致，提请追加行 3 裁决）**：`expand`/`commit`（微架构 §2 M2 状态名 ST_KEY_EXPAND/ST_KEY_COMMIT 原文）、`bank`（微架构「双缓冲 bank」、ICD「存转 bank」用语）、`h`（微架构 I/O 行 w_h_we/w_h_wdata，GCM 哈希子密钥 H=SM4_K(0)） | ⚠ **待入表**（见 R-M2-5）；命名维自检结论：除上述 4 个待入表词根外无其他例外，无禁用项 |

## 7. M2↔M3 接口会签逐信号对照表（装载时序/包内稳定性按 M3 头注释对齐）

| M3 侧（sm4_enc_core.i_rk_data 契约） | M2 侧（sm4_key_exp 输出） | 对照结论 |
|---|---|---|
| `i_rk_data[RK_NUM*STREAM_NUM*RK_W-1:0]`（4096b） | `o_rk_data[RK_NUM*STREAM_NUM*RK_W-1:0]`（4096b） | ✅ 同宽 |
| 布局 `[(k*STREAM_NUM+sid)*RK_W +: RK_W] = RK[k]`（k=0..31） | 输出装配 generate 逐 (k,sid) 直取 `w_rk_bank[w_bank_sel[sid]][sid][k]`，索引式相同 | ✅ 逐位一致 |
| 第 stage 级（1..32）使用 RK[stage-1] | 索引 k=0..31 = KAT RK 列表第 k+1 项（RK[0]=f12186f9 … RK[31]=9124a012） | ✅ 见附录 A 32/32 |
| 「i_rk_data 须在包内保持稳定（M2/M6 保证不换流换键中途变更）」 | 非活跃 bank 只写不读；bank 翻转仅在 ST_KEY_COMMIT 且 i_ctx_idle[sid]=1 的拍执行（该拍 M6 保证无该流新包启动）；翻转只影响目标流切片，其余流不变；M3 流水 33 拍驻留期内该流 o_rk_data 切片恒定 | ✅ 包内稳定成立 |
| i_rk_data 为 M2 的 clk_data 域信号 | M2 全部输出 clk_data 域寄存器/组合直取 | ✅ 同域 |
| 4 lane 共用一份轮密钥选通〔§3.3〕 | M2 每 (k,sid) 供给 1 份 32b（M3 key-mux 侧 4 lane 共用），存储不复制 lane 维 | ✅ 语义一致（存储口径见 R-M2-2） |
| 解密=轮密钥逆序寻址（M6/M4 rk 地址倒序） | M2 全表并行供给，倒序寻址在 M3 消费侧，M2 无涉 | ✅ |
| 装载时序：M3 无装载时序要求（组合直采） | 新钥预写非活跃 bank（32 拍，与在途流量并行），生效=bank 翻转 1 拍完成（原子）；新包自翻转后启动者读新钥 | ✅ 对齐（时序图见 §8） |

## 8. 包边界生效语义（双缓冲 bank）行为说明〔②-6 答〕

```
装载握手（C1）：  M9: i_key_wr/i_key_sid/i_key_data 保持 ──► ST_KEY_IDLE 采样 + o_key_ack(1拍)
                        （引擎忙则不 ack，M9 排队保持，不丢〔异常路径〕）
ST_KEY_EXPAND(32拍)： 逐拍 RK[i]=K[i]^L'(τ(K[i+1]^K[i+2]^K[i+3]^CK[i])) 写【非活跃】bank[~bank_sel][sid]
                        期间【活跃】bank 持续供给 → 该流在途包按【旧钥】执行〔②-6〕
ST_KEY_COMMIT(等待)：  i_ctx_idle[sid]=0 → 等待（新钥预写完成但不生效，旧钥继续服务）
                  ：  i_ctx_idle[sid]=1（该流无在途包且本拍无新包启动，M6 保证）
                        → 1 拍内：bank_sel[sid] 翻转 + o_rk_valid[sid]=1 → ST_KEY_IDLE
生效边界：        翻转拍 T 采样 idle → T+1 起 o_rk_data 为新钥；此后新包最早 T+1 启动，
                  其 M3 级 1 用钥 ≥T+2 → 新包按【新钥】；翻转前进入流水的包全部驻留
                  在 M3 流水内 ≤33 拍，且翻转条件=该流零在途 → 不可能有包横跨翻转
                  ⇒ 「密钥更新=包边界生效、在途包按旧钥完成」〔②-6〕行为成立
换钥请求冲突：    请求与在途包冲突 → 在 ST_KEY_COMMIT 等待/在 M9 排队，不丢〔微架构 异常路径〕
写入未完成：      o_rk_valid[sid]=0（KEY_VALID 位无效〔ICD §7.2 CTX_CTRL〕，复位后同）
```

双缓冲 bank 形式：`w_rk_bank[2][STREAM_NUM][RK_NUM]`（bank × 流 × 轮，每项 32b），每流独立 `w_bank_sel`，换钥只翻转目标流。

## 附录 A：SM4 数值核对记录（KAT GB32907-A1，GB/T 32907-2016 附录 A.1）

- 比对方法：`scripts/m2_kat_rk_check.py`（与 RTL 同构算法模型：S 盒与 M3 sm4_enc_core 同源提取、
  CK[i] 字节=(4i+j)×7 mod 256、FK=(A3B1BAC6,56AA3350,677D9197,B27022DC)、L′=B^(B<<<13)^(B<<<23)），
  用 KAT 密钥 MK=0123456789abcdeffedcba9876543210 跑扩展，RK 与 KAT 文件标准值逐项比对；
  完整记录：tools/golden/selfcheck/m2_kat_rk_check_log.txt。
- **结果：RK[0..31] 32/32 逐项全对**（RK[0]=f12186f9、RK[1]=41662b61、RK[2]=5a6ab19a … RK[31]=9124a012，
  逐项表见日志）。单点核对：CK[0]=00070e15、CK[31]=646b7279（与标准 CK 表一致）。
- **交叉反证**：用 KAT 标准 RK 常量（gen_golden_vectors.c KAT_RK_STD，gmssl 对标）+ 轮函数
  L=B^(B<<<2)^(B<<<10)^(B<<<18)^(B<<<24) 跑加密 → CT=681edf34d206965e86b3e94f536e4246 与 KAT CT 一致
  ⇒ S 盒（=GmSSL S[256]）与轮函数 L 反证正确。
- **根因修正记录（防再犯）**：初版模型把 L 与 L′ 用反（密钥扩展误用 (2,10,18,24)、轮函数误用 (13,23)），
  KAT 0/32 报错 → 以 GmSSL 3.2.0 src/sm4.c（`L32`/`L32_` 宏，golden 环境权威基准）逐行比对定位并修正；
  正确口径：**轮函数 L=^rol2^rol10^rol18^rol24，密钥扩展 L′=^rol13^rol23**。M3 的 sm4_lmat 为轮函数 L，
  实现 (2,10,18,24) 正确，无需修改。
- 迭代基准 A.2（ITER=10^6 → 595298c7…3f66）留 M2/M3 联合回归（M2 密钥扩展+M3 流水全链路），移交验证侧。

## 附录 B：资源/时序预估（供小涛复核）

- 密钥扩展迭代 T′：4×S 盒（case ROM）+ L′(XOR 网 ~2 层) + CK/迭代控制 ≈ 60~100 LUT（微架构估算口径），1 套全核共享。
- 轮密钥存储双缓冲：2 bank × 4 流 × 32 轮 × 32b = 8kb 数据 + bank_sel/valid 少量 FF；
  **实现形态见 R-M2-1**（全表并行读 → 寄存器组映射约 8k FF，或 LUTRAM 全复制）。
- 时钟：clk_data 200MHz；关键路径=单拍 T′ 迭代（S 盒 2~3 级 LUT + L′ XOR 2 层），远小于 M3 单级路径，无时序风险（估算）。

## 风险与未决项

| 编号 | 事项 | 影响/建议 |
|---|---|---|
| R-M2-1 | **轮密钥存储介质与 M3 全表接口的结构性矛盾**：M3 契约 o_rk_data 为全表并行读（每拍 32×4×32b 全可读），块 RAM（单/双口同步读）物理上无法提供 32 读口；32 深全表读只能映射为寄存器组（~8k FF）或全复制 LUTRAM。本版按 U-C 精神实现「行为级推断、禁原语」双缓冲 bank（always_ff，禁原语〔②-13〕满足），映射为 FF/LUTRAM 由综合决定。**若 U-C『BRAM』字面严格要求块 RAM，须 M3 接口配读出缓存/时分读取改造（属 M3 变更，红线禁改）→ 提请经理 + 小涛裁决**：①接受 FF/LUTRAM 映射（8k FF 量级，远低于 U-C 决策时 +32.8k FF 作废口径）②立项 M3 接口变更 ③维持 BRAM 字面+M3 改造 | 未决（停工点判定：本版功能/接口/验收项不受影响，交付+上报） |
| R-M2-2 | 微架构 §2 M2『轮密钥存储 32×128b/流』与 M3 实际契约（每流每轮 32b）口径差 4×（128b/行=§3.3「4 lane 共用 128b 选通结果」的放大口径，M3 交付版 key-mux 已收敛为 32b/轮）。本版按 M3 契约（任务指定接口基准）取 32b/行/流/银行，存储较微架构文字少 4×；微架构文字留勘误（下轮修订，不改冻结文档） | 建议记录勘误 |
| R-M2-3 | H=SM4_K(0) 与 H²~H⁴ 预计算（微架构 §2 M2 功能②③、状态 ST_KEY_H_CALC/ST_KEY_H_POW）超出本任务功能清单（任务功能=密钥扩展/存储/双缓冲/M3 供给），**本版未实现**；微架构 I/O 行 w_h_we/w_h_wdata 已按名预留 `o_h_we/o_h_wdata`（恒 0）。GF 幂实现方案（复用 M5 乘法器 vs 专用小型乘法器）本就待设计门裁决 | 待经理补排任务 |
| R-M2-4 | M3 lint 补漏结果：UNDRIVEN=0/UNUSED=0（判据 PASS）；1×WIDTH 观察项（sm4_enc_core.sv:414 索引表达式位宽显式化建议）。按红线不改 M3（追加要求仅授权 UNDRIVEN/UNUSED 最小修复，本例无需修复），WIDTH 项留记录待下轮/经理裁决 | 观察项 |
| R-M2-5 | 命名维：词典 v1.1 外词根 4 个——`expand`/`commit`（微架构状态名原文）、`bank`（微架构/ICD 用语）、`h`（微架构 w_h_* 用名）。建议入表为追加行 3（词典修订 + decision_log 记录），入表前本模块沿用微架构原名保集成一致 | 待裁决入表 |
| R-M2-6 | RTL 级数值验证深度：KAT 32/32 为同构模型比对（S 盒与 M3 同源、算法经 GmSSL 源码逐行核对、加密 CT 交叉反证）；RTL 本身未经仿真器实测（边界：不写验证环境），TC-ALG-1/2 由小孙 KAT TB 覆盖；A.2 迭代 10^6 留 M2/M3 联合回归 | 移交验证 |
| R-M2-7 | 环境记录：本机 temp 目录文件被终端 DLP（E-SafeNet）透明加密，PowerShell 读取呈密文（Python/sftp 链路正常）；抓取 gmssl 基准源码改走 SSH stdout 方式。不影响交付物（工作区文件与远程日志均验证为明文） | 环境备忘 |
