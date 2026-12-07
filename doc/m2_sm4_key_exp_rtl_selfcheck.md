# M2 `sm4_key_exp` RTL 自审清单（六维）+ SM4 数值核对附录

> 模块：rtl/sm4_key_exp/sm4_key_exp.sv（M2：SM4 密钥扩展与轮密钥存储/供给，全核共享 1 套，N=4 流）
> 依据：doc/microarch_v0.3.md §2 M2（U-C〔D-2026-12-07-1〕、双缓冲 bank〔②-6〕）；R-M2-1 裁决=选项 B
> 改 M3 适配真 BRAM〔D-2026-12-07-7〕；GB/T 32907-2016；
> rtl/sm4_enc_core/sm4_enc_core.sv 装载通道/读出缓存契约（M2/M3 会签基准）；寄存器契约 D-2026-12-07-1；
> doc/naming_dictionary.md v1.2（追加行 1~4，D-2026-12-07-4/5/6/7）；DEF-2026-12-07-1（lint 实测前置）、
> lessons_learned 2026-12-07-2（可综合性维须附 lint 实测输出）。
> 自审日期：2026-12-07（**改后重出版**：D-2026-12-07-7 变更后六维复审 + §7 会签表随改重出）；自审人：小刘（RTL）。
> 证据文件：sim/vlogan_m2/vlogan_m2.log、sim/vlogan_m3/vlogan_m3.log、sim/lint_m2/lint_m2.log、
> sim/lint_m3/lint_m3.log（10.10.30.100）、tools/golden/selfcheck/m2_kat_rk_check_log.txt、
> scripts/remote_vlogan_check_m2.py、scripts/remote_vlogan_check_m3.py、scripts/m2_kat_rk_check.py。

---

## 1. 维度①：接口（含 M2↔M3 接口会签逐信号对照表）

| 检查项 | 结论 |
|---|---|
| 端口命名：i_/o_ 前缀、内部 w_ 前缀、clk_data、rst_data_n〔规则 §3〕 | ✅ |
| 功能端口与微架构 §2 M2 输入输出对应：`i_key_in/i_key_load/o_key_ack`（本版命名 `i_key_data/i_key_wr/o_key_ack`，C1 握手语义不变，见下注）、w_rk_wdata/w_rk_waddr/w_rk_we（内部写口，本版 32b/行口径见 R-M2-2）、w_h_we/w_h_wdata（预留 `o_h_we/o_h_wdata`，恒 0，见 R-M2-3） | ✅ 全部具备（微架构 I/O 行为示意名，落地命名对照词典） |
| 装载接口只定义不实现 M8/M9（寄存器契约 D-2026-12-07-1） | ✅ i_key_* 装载口 + req/ack 握手，寄存器/装载通路在 M8/M9 |
| 轮密钥供给=装载通道 + 活跃 bank 号（`o_rk_load_valid/sid/bank/addr/data`、`i_rk_load_ready`、`o_rk_bank_sel`）〔D-2026-12-07-7〕；原 `o_rk_data` 全表并行读口删除（R-M2-1 选项 B：块 RAM 无 32 读口，由 M3 读出缓存替身承担） | ✅ 见 §7 会签表 |
| valid 类输出不依赖输入推进信号的组合逻辑〔规则 §4.5〕 | ✅ o_rk_valid/o_key_ack 均为寄存器输出 |
| 接口契约注释固化：C1 握手（M9 保持 req 至 ack、ack=1 拍脉冲）、包内稳定、包边界生效时序 | ✅ 头注释固化 |
| 未触碰已冻结顶层/协议接口（ICD §1/§2 零增删；pkg/寄存器映射零触碰） | ✅ |

注：微架构 I/O 行的 `i_key_in`/`i_key_load` 为示意名；本版按词典「对象_属性」落地为 `i_key_data`/`i_key_wr`（wr=写/装载动作词根已入表），语义=寄存器契约 C1「req/ack 握手 + 数据保持」，与 M8/M9 装载通路对齐。

## 2. 维度②：位宽

| 检查项 | 结论 |
|---|---|
| 密钥=128b〔答 1.5〕、块=128b〔标准〕、轮密钥=32b〔标准〕、SID=2b〔U-4 已签〕、轮数=32〔标准〕 | ✅ 与 ICD/微架构逐位一致 |
| 装载通道位宽核算：o_rk_load_data=32b、o_rk_load_addr=5b（0..31）、sid=2b、bank=1b、ready=1b、o_rk_bank_sel=4b；BRAM 地址 {bank,sid,addr}=1+2+5=8b，256 行×32b=8kb，索引上界 1×128+3×32+31=255，无截断 | ✅ |
| 参数显式：STREAM_NUM=4、SID_W=2、KEY_W=128、BLK_W=128、RK_W=32、RK_NUM=32 | ✅ |
| 全部端口/信号位宽显式声明，无依赖默认 1 位〔规则 §4.1〕 | ✅ |
| 迭代计数 w_exp_cnt=5b（0..31）与 w_rk_waddr=5b（32 项）核算一致 | ✅ |
| K 字布局显式：i_key_data[127:96]=MK0 … [31:0]=MK3（大端字序，与 KAT KEY 串一致，注释固化） | ✅ |

## 3. 维度③：复位

| 检查项 | 结论 |
|---|---|
| 复位样式 `always_ff @(posedge clk_data or negedge rst_data_n)` 异步断言、同步释放在 M1/M9〔答 3.4/②-12〕 | ✅ 与 M4/M3 基线一致 |
| 复位清零覆盖：w_state/w_sid/w_key_w0..3/w_exp_cnt/w_rk_valid_r/o_key_ack/o_h_we/o_h_wdata/w_bank_sel/w_ld_cnt/w_ld_valid_r/w_ld_sid_r/w_ld_bank_r/w_ld_addr_r 全清 | ✅ |
| 轮密钥存储阵列 w_rk_ram（BRAM）与其读数据寄存 w_rk_rdata 不复位（复位后 o_rk_valid=0 表示轮密钥无效〔微架构 异常路径〕；BRAM 写口/输出寄存不复位利于块 RAM 推断，内容由装载流程重建） | ✅ 行为说明固化 |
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

**lint 实测结果（M2+M3，D-2026-12-07-7 改后重跑，DEF-2026-12-07-1 前置门禁〔lessons_learned 2026-12-07-2〕）**：

| 对象 | 命令 | 产物 | 结果 | 判据（UNDRIVEN=0/UNUSED=0） |
|---|---|---|---|---|
| M2 sm4_key_exp | `verilator --lint-only -sv -Wall --top-module sm4_key_exp`（10.10.30.100） | sim/lint_m2/lint_m2.log | 0 警告（日志为空）、exit 0 | ✅ UNDRIVEN=0、UNUSED=0，**PASS** |
| M3 sm4_enc_core | `verilator --lint-only -sv -Wall --top-module sm4_enc_core`（同上） | sim/lint_m3/lint_m3.log | 0 警告（日志为空）、exit 0 | ✅ UNDRIVEN=0、UNUSED=0，**PASS**（原 1×WIDTH 观察项已随本次改造显式位宽化修复，**R-M2-4 关闭**） |

| 检查项 | 结论 |
|---|---|
| vlogan 编译：`vlogan -full64 -sverilog -timescale=1ns/1ps -work lib_rtl`（pkg+sm4_key_exp），VLOGAN_EXIT=0、error=0（1 条 warning 为 VCS 平台 banner LNX_OS_VERUN，非 RTL） | ✅ 证据 sim/vlogan_m2/vlogan_m2.log〔D-2026-12-07-2，改后更新〕 |
| vlogan 编译 M3（pkg+sm4_enc_core）：VLOGAN_EXIT=0、error=0（同上平台 banner） | ✅ 证据 sim/vlogan_m3/vlogan_m3.log（改后更新） |
| **可综合性维引用 lint 报告编号**：LINT-M2-2026-12-07（sim/lint_m2/lint_m2.log）、LINT-M3-2026-12-07（sim/lint_m3/lint_m3.log）——均无 UNDRIVEN/UNUSED/其他警告 | ✅ **PASS**（DEF-2026-12-07-1：不以目检+编译代替 lint 实测） |
| 禁原语例化〔②-13〕；**轮密钥存储真 BRAM 行为级推断形态**〔U-C 严格执行，D-2026-12-07-7〕：简单双口 RAM 描述——口 A 写（`always_ff`+写使能）、口 B 读（`always_ff`+读使能+读数据寄存不复位），`(* ram_style="block" *)` 属性锁定块 RAM 映射（属性非原语）；阵列 256 行×32b=8kb（{bank,sid,addr}）→ **1 块 RAMB18/RAMB36（估算）**，最终映射待综合确认（小涛复核）；S 盒 case 行为级 ROM 推断 | ✅ |
| 无 $display/#delay/initial/不可综合语句〔规则 §4.9〕；函数全部 automatic、无静态变量 | ✅ |
| 状态机四态完备：ST_KEY_IDLE/ST_KEY_EXPAND/ST_KEY_LOAD/ST_KEY_COMMIT + default 兜底回 IDLE | ✅ |
| 无锁存：组合 always_comb 全赋值；时序 always_ff 全分支赋值（o_key_ack 默认 0 语义） | ✅ verilator -Wall 无 LATCH 警告 |

## 6. 维度⑥：命名维（对照词典 v1.2）

| 检查项 | 结论 |
|---|---|
| 词根对照（v1.2 追加行 1~4）：sm4/sbox/lmat/fk/ck/key/rk/ctx/sid/wr/ack/req/valid/ready/cnt/num/lane/stage/idx/addr/bank/expand/commit/h/load/sel/w_/i_/o_/ST_ 前缀 | ✅ 全部在表内，用法与 M4/M3/M2 基线一致 |
| 无单/双字母无语义名、无拼音、无驼峰混拼、同对象无多种写法〔词典 §6〕 | ✅（函数局部变量 w_ck_idx 等亦符合 w_ 前缀） |
| 装载通道/读出缓存新词根入表：`load`（装载，o_rk_load_*/i_rk_load_*、ST_KEY_LOAD 状态语义）、`sel`（选择，o_rk_bank_sel/w_bank_sel 既有用法追认）〔D-2026-12-07-7〕 | ✅ 入表为追加行 4，decision_log 已记录 |
| 词典外词根 4 个（expand/commit/bank/h）已由追加行 3〔D-2026-12-07-6〕入表（R-M2-5 关闭） | ✅ |

## 7. M2↔M3 接口会签逐信号对照表（D-2026-12-07-7 改后重出；装载时序契约 T-L1~T-L7 随表固化）

> 变更背景：R-M2-1 裁决=选项 B（改 M3 适配真 BRAM〔D-2026-12-07-7〕）。原 `o_rk_data`/`i_rk_data`
> 4096b 全表并行接口（块 RAM 无法提供 32 读口）改造为 **M2→M3 轮密钥装载通道 + M3 读出缓存**；
> 外部顶层契约（ICD）零触碰，M2/M3 为内部模块，端口增删随本会签表走。

### 7.1 逐信号对照表

| M2 侧（sm4_key_exp） | M3 侧（sm4_enc_core） | 位宽 | 对照结论 |
|---|---|---|---|
| `o_rk_load_valid`（出） | `i_rk_load_valid`（入） | 1 | ✅ 同名相对、同宽 |
| `o_rk_load_sid`（出） | `i_rk_load_sid`（入） | SID_W=2 | ✅ |
| `o_rk_load_bank`（出） | `i_rk_load_bank`（入） | 1 | ✅ 目标 bank=写侧非活跃 bank |
| `o_rk_load_addr`（出） | `i_rk_load_addr`（入） | 5 | ✅ 轮密钥下标 0..31（自描述） |
| `o_rk_load_data`（出） | `i_rk_load_data`（入） | RK_W=32 | ✅ |
| `i_rk_load_ready`（入） | `o_rk_load_ready`（出） | 1 | ✅ 反向握手（M3 本版恒 1，预留反压〔T-L7〕） |
| `o_rk_bank_sel`（出） | `i_rk_bank_sel`（入） | STREAM_NUM=4 | ✅ 每流活跃 bank 号；M2 寄存器直出、M3 缓存读选通组合直用不打拍〔T-L3〕 |
| ~~`o_rk_data`（4096b 全表并行读口）~~ | ~~`i_rk_data`（4096b 全表）~~ | — | ❌ **删除**（R-M2-1 选项 B）；替身=M3 读出缓存读出口 `w_rk_table`，布局逐位一致：`[(k*STREAM_NUM+sid)*RK_W +: RK_W]=RK[k]`，第 stage 级用 RK[stage-1] |

存储/缓存口径对照：

| 侧 | 形态 | 口径 |
|---|---|---|
| M2 轮密钥存储 | **真 BRAM 简单双口**（`w_rk_ram`，口 A 写=密钥扩展、口 B 读=装载通道，ram_style="block"） | 2 bank×4 流×32 轮×32b=8kb（{bank,sid,addr} 256 行）；双缓冲=写非活跃 bank〔②-6〕 |
| M3 读出缓存 | 寄存器缓存 `w_rk_cache[2][4][32]`（只写非活跃 bank；读出口 `w_rk_table`） | 2×4×32×32b=8k FF/实例（估算）；4:1 key-mux 每拍全选通结构不变（缓存即原表式读口替身） |
| 解密逆序 | 装载地址倒序：集成侧对 `i_rk_load_addr` 按位取反（5b，=31-addr） | 即微架构「M6/M4 轮密钥地址倒序」口径；addr 字段=「轮密钥地址」载体，M3 数据通路零改动 |
| 时钟域 | 全部信号 clk_data 域（M2 寄存器/BRAM 读寄存直出） | ✅ 无 CDC |
| 4 lane 共用 | 缓存不复制 lane 维，每 (sid,k) 一份 32b，M3 每级 4 lane 共用选通〔§3.3〕 | ✅ 与改前一致 |

### 7.2 装载时序契约 T-L1~T-L7（微架构 §2 M2/M3 未覆盖装载通道，本表固化〔D-2026-12-07-7〕）

| 编号 | 契约 |
|---|---|
| T-L1 | 装载以字为单位自描述传输 `{bank, sid, addr, data}`；`o_rk_load_valid`=字有效、`i_rk_load_ready`=接收就绪，valid&&ready 完成 1 字握手；批=每次换钥 1 批 32 字（bank=~bank_sel[sid]、addr=0..31 顺序），valid 可间断（**分批**发射自然支持，反压/未来扩展场景） |
| T-L2 | M2 仅在 32 字全部握手完成后离开 ST_KEY_LOAD 进 ST_KEY_COMMIT → bank 翻转前 M3 预装载 bank **必然完整** |
| T-L3 | `o_rk_bank_sel` = M2 `w_bank_sel` 寄存器直出，M3 缓存读选通组合直用、**不打拍**；翻转拍 T 采样 i_ctx_idle=1 → T+1 起 M3 读出新钥（与改前 o_rk_data 逐拍一致）；新包最早 T+1 启动、级 1 用钥 ≥T+2 → 新包按新钥〔②-6〕 |
| T-L4 | 在途包稳定：bank 翻转仅在该流零在途时发生〔②-6〕；M2/M3 两侧均只写非活跃 bank → 活跃侧自上次翻转后不再被写，M3 流水 33 拍驻留期内读值恒定〔包内稳定〕 |
| T-L5 | 装载期间（EXPAND/LOAD）旧钥持续服务：M2 活跃 BRAM bank 与 M3 活跃缓存 bank 均不被写 |
| T-L6 | 复位：BRAM/缓存阵列不复位；复位后 o_rk_valid=0（KEY_VALID=0〔ICD §7.2 CTX_CTRL〕）→ 消费侧门控；复位后首包前须完成换钥装载（与改前一致） |
| T-L7 | `i_rk_load_ready` 本版恒 1（M3 寄存器缓存无反压）；若未来拉低，M2 按 valid/ready 源端模式暂停发射并保持 FSM（分批能力预留）；**换钥全程 = EXPAND 32 拍 + LOAD ≥32 拍 + COMMIT 含 512 拍固定等待（实测 ≈579 拍）；写钥后约 579 拍内包边界不切换（在途包按旧钥完成），时延过后的首个包边界生效（翻转 +1 拍视图切换）**〔D-2026-12-07-14 A 时延语义裁决，2026-12-07 更新定稿〕；换钥低频、吞吐无关，包级性能语义其余不变（4 块/拍@200M、adv 推进、J0 插槽） |

## 8. 包边界生效语义（双缓冲 bank）行为说明〔②-6 答〕

```
装载握手（C1）：  M9: i_key_wr/i_key_sid/i_key_data 保持 ──► ST_KEY_IDLE 采样 + o_key_ack(1拍)
                        （引擎忙则不 ack，M9 排队保持，不丢〔异常路径〕）
ST_KEY_EXPAND(32拍)： 逐拍 RK[i]=K[i]^L'(τ(K[i+1]^K[i+2]^K[i+3]^CK[i])) 经 BRAM 口 A 写【非活跃】bank[~bank_sel][sid]
                        期间【活跃】bank 持续供给 → 该流在途包按【旧钥】执行〔②-6〕
ST_KEY_LOAD(≥32拍)：  BRAM【非活跃】bank 32 字经装载通道批量送 M3 读出缓存【非活跃】bank
                        （字自描述 valid/ready 握手，可分批〔T-L1〕；全部完成才 COMMIT〔T-L2〕）
ST_KEY_COMMIT(等待)：  i_ctx_idle[sid]=0 → 等待（新钥预写完成但不生效，旧钥继续服务）
                  ：  i_ctx_idle[sid]=1（该流无在途包且本拍无新包启动，M6 保证）
                        → 1 拍内：bank_sel[sid] 翻转 + o_rk_valid[sid]=1 → ST_KEY_IDLE
                        （o_rk_bank_sel 寄存器直出 → M3 缓存读选通同拍切换、不打拍〔T-L3〕）
生效边界：        翻转拍 T 采样 idle → T+1 起 M3 缓存读出新钥（与改前 o_rk_data 逐拍一致）；
                  此后新包最早 T+1 启动，其 M3 级 1 用钥 ≥T+2 → 新包按【新钥】；翻转前进入
                  流水的包全部驻留 M3 流水 ≤33 拍，且翻转条件=该流零在途 → 不可能有包横跨
                  翻转 ⇒ 「密钥更新=包边界生效、在途包按旧钥完成」〔②-6〕行为成立（不变）
换钥请求冲突：    请求与在途包冲突 → 在 ST_KEY_COMMIT 等待/在 M9 排队，不丢〔微架构 异常路径〕
写入未完成：      o_rk_valid[sid]=0（KEY_VALID 位无效〔ICD §7.2 CTX_CTRL〕，复位后同）
```

双缓冲 bank 形式：M2 侧 `w_rk_ram`（真 BRAM 简单双口，{bank,sid,addr} 256 行×32b）；
M3 侧 `w_rk_cache[2][STREAM_NUM][RK_NUM]`（寄存器缓存，读出口 `w_rk_table` 布局=原 i_rk_data）；
每流独立 `w_bank_sel`，换钥只翻转目标流，装载只写两侧非活跃 bank。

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
- **改后复核记录（D-2026-12-07-7，2026-12-07）**：M2 存储/装载通路与 M3 读出缓存改造后重跑
  `scripts/m2_kat_rk_check.py` → **RK 32/32 PASS 不回退**、加密交叉反证 PASS（存储/传输改造不触碰
  算法路径：S 盒/CK/L′/迭代顺序零改动；装载通道地址=轮密钥下标，逐字保序）。
  记录：tools/golden/selfcheck/m2_kat_rk_check_log.txt（含 RECHECK 注记）。RTL 级 KAT 仿真回归由
  小孙按新会签表适配 TB 后重跑（TC-ALG-1/2、TC-KEY-1），本任务不动 TB。

## 附录 B：资源/时序预估（供小涛复核，D-2026-12-07-7 改后口径）

- 密钥扩展迭代 T′：4×S 盒（case ROM）+ L′(XOR 网 ~2 层) + CK/迭代控制 ≈ 60~100 LUT（微架构估算口径），1 套全核共享。
- **轮密钥存储（M2）**：双缓冲 2 bank×4 流×32 轮×32b=8kb，真 BRAM 简单双口行为级推断
  （ram_style="block"）→ **约 1 块 BRAM18（或 RAMB36）（估算）**〔U-C 口径：FF 寄存方案作废〕；
  最终块数/映射形态待综合报告确认（小涛复核项）。
- **轮密钥读出缓存（M3）**：2 bank×4 流×32 轮×32b = **8192 FF/实例（估算）**（寄存器缓存，
  4:1 key-mux 每拍全选通要求多读口，无法入 BRAM）。⚠ 集成口径（微架构 §2：M3 ×8 条实例）
  合计约 **65k FF（估算）**，高于改前 M2 全局表（≈8k FF）——此为「真 BRAM + M3 读出缓存」
  结构的固有代价（每实例需本地多读口缓存），**已提请小涛复核**；若需压 FF，集成窗口可评估
  共享缓存/实例裁剪方案（不属本次变更范围）。
- 时钟：clk_data 200MHz；M2 关键路径=单拍 T′ 迭代（与改前同）；新增装载通路为 BRAM 读寄存→
  寄存器缓存写（1 级路径），无时序风险（估算）；M3 缓存读出口→key-mux 为纯布线+4:1 mux
  （与改前 i_rk_data 直采同构）。

## 风险与未决项

| 编号 | 事项 | 影响/建议 |
|---|---|---|
| R-M2-1 | **轮密钥存储介质与 M3 全表接口的结构性矛盾**：M3 契约 o_rk_data 为全表并行读（每拍 32×4×32b 全可读），块 RAM（单/双口同步读）物理上无法提供 32 读口 | ✅ **关闭（D-2026-12-07-7）**：裁决=选项 B 改 M3 适配真 BRAM——M2 存储改真 BRAM 简单双口推断（U-C 严格执行），M3 加读出缓存（缓存即原表式读口替身），o_rk_data/i_rk_data 删除、装载通道+bank_sel 会签（§7）；换钥全程 +32 拍（吞吐无关），包边界生效/性能语义不变 |
| R-M2-2 | 微架构 §2 M2『轮密钥存储 32×128b/流』与 M3 实际契约（每流每轮 32b）口径差 4×（128b/行=§3.3「4 lane 共用 128b 选通结果」的放大口径，M3 交付版 key-mux 已收敛为 32b/轮）。本版按 M3 契约（任务指定接口基准）取 32b/行/流/银行，存储较微架构文字少 4×；微架构文字留勘误（下轮修订，不改冻结文档） | 建议记录勘误 |
| R-M2-3 | H=SM4_K(0) 与 H²~H⁴ 预计算（微架构 §2 M2 功能②③、状态 ST_KEY_H_CALC/ST_KEY_H_POW）超出本任务功能清单（任务功能=密钥扩展/存储/双缓冲/M3 供给），**本版未实现**；微架构 I/O 行 w_h_we/w_h_wdata 已按名预留 `o_h_we/o_h_wdata`（恒 0）。GF 幂实现方案（复用 M5 乘法器 vs 专用小型乘法器）本就待设计门裁决；后续实现时 H 计算可复用装载通道写 M3/直接供 M5（留补排设计） | 待经理补排任务 |
| R-M2-4 | M3 lint WIDTH 观察项（sm4_enc_core 索引表达式位宽显式化） | ✅ **关闭（D-2026-12-07-7）**：随本次 M3 key-mux 改造显式位宽化（`int'()` 转换），verilator -Wall 双模块 0 警告 |
| R-M2-5 | 命名维：词典 v1.1 外词根 4 个——`expand`/`commit`/`bank`/`h` | ✅ **关闭**：追加行 3〔D-2026-12-07-6〕入表（词典 v1.2）；本次装载通道新词根 `load`/`sel` 随追加行 4 入表〔D-2026-12-07-7〕 |
| R-M2-6 | RTL 级数值验证深度：KAT 32/32 为同构模型比对（S 盒与 M3 同源、算法经 GmSSL 源码逐行核对、加密 CT 交叉反证）；RTL 本身未经仿真器实测（边界：不写验证环境），TC-ALG-1/2 由小孙 KAT TB 覆盖；A.2 迭代 10^6 留 M2/M3 联合回归 | 移交验证（改后回归重跑见下 R-M2-8） |
| R-M2-7 | 环境记录：本机 temp 目录文件被终端 DLP（E-SafeNet）透明加密，PowerShell 读取呈密文（Python/sftp 链路正常）；抓取 gmssl 基准源码改走 SSH stdout 方式。不影响交付物（工作区文件与远程日志均验证为明文） | 环境备忘 |
| R-M2-8 | **TB 适配移交（D-2026-12-07-7 随访）**：tb_unit_sm4_key_exp/tb_unit_sm4_enc_core 仍连旧端口 o_rk_data/i_rk_data，接口改造后 TB 编译将失败；按边界「不写/不改验证环境」，TB 适配（改接装载通道+bank_sel、TC-KEY-1 时序按 T-L1~T-L7 重锚定）与 KAT 回归重跑由小孙按 §7 会签表执行 | 移交小孙（改后 KAT 仿真回归由小孙重跑） |
| R-M2-9 | **资源影响（估算，小涛复核）**：M2 BRAM ≈1 块（8kb 简单双口）；M3 读出缓存 ≈8k FF/实例 ×8 实例集成口径 ≈65k FF（估算），高于改前 M2 全局表 ≈8k FF——真 BRAM+读出缓存结构固有代价；若资源门复核超标，集成窗口评估共享缓存/裁剪（不回退 U-C/本次裁决） | 待小涛复核 |
