# SM4-GCM 架构/微架构框图 图说 v0.2（TPL-004 交付物）

> **性质**：三套框图（总体架构 / 模块框图 / 逐模块逻辑框图）的说明、依据追溯与一致性自查（起草：xiaosong 架构可视化，2026-12-07）。
> **输入基线**：`doc/microarch_v0.3.md`（**模块逻辑框图主源**：§1 顶层、§2 M1~M10、§3 SM4 结构、§4 GHASH 结构、§5 CDC 落点表）；`doc/icd_draft_v0.1.md`（v0.4：IF-1~IF-10、TUSER 48b 位段、Tag 口、双向存转 64KB）；`doc/naming_dictionary.md`（v1.2 模块名基线）；`doc/decision_log.md`（D-2026-12-04-7/8、D-2026-12-07-1/4/7/8/9）。
> **红线**：不新增未定义接口、不改方案结构；全部信息可溯源至上述文档；差异一律进 §5「风险与待确认」，不自行改结构。

---

## 0. 交付物总目录

| # | 文件 | 内容 | 版本 |
|---|---|---|---|
| 1 | `doc/arch_top.drawio` | 工程总体架构：双工端口组、M1~M10 互连、双时钟域分区、CDC C1~C8 隔离带、IF-1~IF-10 对应 | **v0.2 更新** |
| 2 | `doc/arch_block.drawio` | 模块框图：M1~M10 十模块框 + 信号级互连（512b=4blk/拍、rk_load 装载通道、包描述符、H 供给、J0 通道、寄存器/CDC 侧带），连线标信号组名 | **新建** |
| 3 | `doc/arch_logic_m1.sm4_gcm_top.drawio` … `arch_logic_m10.gcm_err_obs.drawio` | 十张逐模块逻辑框图（端口框/内部数据通路含关键参数/ST_ 状态机链+错误分支/缓冲 FIFO/时钟复位标注） | **新建 ×10** |
| 4 | `doc/arch_diagram_notes.md`（本文件） | 三套图总目录+逐图依据+一致性自查 | **v0.2** |
| — | `tools/gen_arch_lib.py` / `gen_arch_frame.py` / `gen_arch_top.py` / `gen_arch_block.py` / `gen_arch_logic.py` / `gen_arch_logic2.py` | 生成脚本（可复现，`python` 依次执行即重建全部 12 图） | 新建/更新 |
| — | `tools/check_drawio.py` | 全量自检脚本（良构/坐标 10 倍/ID 唯一语义化/全正交） | 更新 |
| — | `doc/arch_microarch.drawio`（v0.1 期旧图） | 本次不在交付清单内，保留原状 | 未动 |

**复现方法**：`cd tools && python gen_arch_top.py && python gen_arch_block.py && python gen_arch_logic.py && python gen_arch_logic2.py && cd .. && python tools/check_drawio.py`。

---

## 1. 绘图规范落实（12 图通用）

| 规范项 | 落实 |
|---|---|
| 中轴对称 | X_center=500：arch_block 容器 140..860 与端口列 20..120/880..980 严格镜像；M5 乘法器 4 列中心 320/440/560/680 镜像；M6/M7 FSM 链跨距中点=500 |
| 网格整除 | 全部坐标/尺寸/拐点=10 的整数倍（生成器 `gen_arch_lib.edge` 对拐点做 ×10 吸附，`check_drawio.py` 复核=0 违例） |
| 正交走线 | 全部连线 `edgeStyle=orthogonalEdgeStyle;rounded=0;html=1;`，拐点 `Array as="points"` 显式锁定；1 对多分发用镜像 `exitX/entryX` 锚点 |
| 走线走廊 | arch_top：CDC 走廊 x=140/260/380/500/620/740/860；arch_block：反馈虚线走廊 x=150/850；逻辑图：反馈走廊 x=200/800（距内容区 260/740 恰 60px）；反馈/异常/CDC 线全虚线且不穿框 |
| 配色 | 接口/控制/读通路 `#dae8fc→#7ea6e0`；缓存/RAM/状态机 `#e1d5e7→#b598c9`；执行/计算/写通路 `#fff2cc→#ffd966`；队列/FIFO `#d5e8d4→#97d077`；域容器灰、CDC 隔离带白底虚线 |
| 文本 | 标题 fontSize=12 加粗、正文 11；`whiteSpace=wrap`+左右 8px 内边距；连线标签白底 |
| 图元 ID | `c_` 容器 / `n_` 模块 / `e_` 连线，语义化唯一（check 脚本核验 dup=0、bad_id=0） |
| 图例 | 每图左上角（40,30~40），含四色域/线型/走廊约定 |

---

## 2. 图 1 `arch_top.drawio` v0.2 —— 工程总体架构

结构沿用 v0.1（clk_cfg 域 M8/M9 → CDC 隔离带 C1~C8 徽标 → clk_data 域 M1 内 ENC/DEC 对称列 + 上下文/错误观测 + IF-1~IF-10 端口框），**v0.2 更新点与依据**：

| 更新点 | 图内标注 | 依据 |
|---|---|---|
| M7~M10 新命名 | M7 gcm_axis_if / M8 gcm_regs / M9 gcm_cfg_cdc / M10 gcm_err_obs | naming_dictionary §2（D-2026-12-07-4 命名勘误） |
| M2/M3 装载通道 T-L | n_ctx→ENC/DEC 列连线标「装载通道 rk_load_*/o_rk_bank_sel（T-L1~T-L7）」；n_m2 标「轮密钥真 BRAM 推断 ram_style=block〔U-C〕」 | D-2026-12-07-7（选项 B 改 M3 适配真 BRAM）/ D-2026-12-07-8（维持 B）/ D-2026-12-07-9 随访（rk_load_* 握手+ST_KEY_LOAD） |
| M3 读出缓存标注 | n_m3e/n_m3d 标「32 级全展开·读出缓存(双 bank)〔D-7〕·key-mux 4:1」 | D-2026-12-07-7（M3 加读出缓存）/ microarch §3.3 |
| M7 输出存转口径 | 「环形存转 64KB（512b×1024+描述符 FIFO 16）」，替换 v0.1「双 bank ping-pong」旧口径 | microarch §2 M7（环形存转）〔D-2026-12-04-8〕 |
| 寄存器映射状态 | n_m8 标「寄存器映射已签字冻结〔D-2026-12-07-1 A〕」 | decision_log D-2026-12-07-1（A=确认，③-8 闭环）（与 microarch/ICD 旧文「待签」的差异见 §5-2） |
| R-6 方案① | e_err_enc 标注「J0 空闲槽调度〔R-6=方案①〕」 | D-2026-12-07-1 B（R-6=方案① 空闲槽注入） |

其余模块框/端口框/CDC 徽标逐项对应 microarch §1.1/§5 与 ICD §1（IF-1~IF-10 一一对应不新增），沿用 v0.1 连线拓扑（未改结构）。

---

## 3. 图 2 `arch_block.drawio` —— 模块框图（信号级互连）

M1 为大容器（纯结构集成），内含 M2/M4/M10 上排、M3/M5/M6 中排、M7 通栏下排（三列栅格中心 270/500/730 镜像）；M8/M9 置 clk_cfg 域容器；CDC 隔离带三徽标（C1/C2、C3/C4、C5~C8）。**连线信号组名（全部溯源）**：

| 连线 | 信号组名 | 源 |
|---|---|---|
| M8→M9 | 寄存器读写侧带（KEY/IV_INIT/CTRL） | microarch §2 M8/§5 C1~C3 |
| M9→M2 | i_key_in 128b·i_key_load·o_key_ack（C1/C2 落地） | microarch §2 M2 输入输出 |
| M9→M6 | C3 MODE/CORE_EN 双 FF·C4 软复位 | microarch §5 C3/C4 |
| M10→M9 | C5 状态影子·C6 计数快照·C7/C8 事件回执 | microarch §5 C5~C8 |
| M2→M3 | **装载通道 T-L1~T-L7：rk_load_valid/ready/data 128b/addr 5b + o_rk_bank_sel** | D-2026-12-07-9 随访（T-L1~T-L7 装载时序契约）+ naming_dictionary 追加行 4 |
| M2→M5 | w_h_pow 4×128b（H,H²,H³,H⁴ 按 SID 选通） | microarch §2 M5/§4.2 |
| M6→M4 | i_pkt_start·i_sid·i_payload_blocks（PKT_LEN/AAD_LEN 换算） | microarch §2 M4 输入输出 |
| M4→M3 | o_ctr_blocks 4×128b + o_j0 128b（J0 空闲槽注入） | microarch §2 M4/§3.4（R-6=方案①） |
| M3→M5 | w_j0_enc 128b（E_K(J0)→Tag 异或） | microarch §3.4 + Tag=GHASH⊕E_K(J0)〔标准〕 |
| M6→M5 | i_blk 4×128b·i_blk_valid 4b·i_phase（AAD/DATA/LEN 切段） | microarch §2 M5 输入输出/§2 M6 切段 |
| M5→M6 | o_tag_calc 128b·o_tag_match | microarch §2 M5 输出 |
| M6→M3 | i_block_in 4×128b·i_sid（载荷块→CTR 加密） | microarch §2 M3 输入输出 |
| M3→M7 | o_block_out 4×128b·o_blk_valid·o_sid（⊕ 载荷块） | microarch §2 M3 输出 |
| M5→M7 | o_tag_calc 128b→包描述符/Tag FIFO（保持至包尾） | microarch §2 M5 缓冲〔D-2026-12-04-8〕 |
| M7→M6 | 512b 块流·i_sop/i_tlast/i_tuser 48b·i_pkt_byte_cnt 36b | microarch §2 M6 输入输出/ICD §3 |
| M6→M7 | 包描述符结论（放行/丢弃）·o_tag_valid·o_bypass·o_ctx_sw | microarch §2 M6/§2 M7 ST_OUT_CHECK |
| M7→M6 | 反压联动 ready（虚线，x=150 走廊） | microarch §2 M7 异常路径（数据不丢） |
| M6→M10 | o_err_* E1~E6 脉冲（虚线） | microarch §2 M10/ICD §5 |
| 端口列 | IF-1/2/7 入、IF-3/5/4/6 出、IF-8→M8、错误端口组 E1~E7 | ICD §1/§2/§5（不新增） |

---

## 4. 图 3a~3j 十张模块逻辑框图（依据 microarch v0.3 §2 逐模块表）

| 图 | 关键内部结构（图内标注） | 状态机 | 依据 |
|---|---|---|---|
| m1 sm4_gcm_top | M2~M10 集成排布、CDC 边界、复位派生 rst_data_n/rst_cfg_n、参数化清单（DATA_W=512/SM4 32 级/GHASH 2~3 级/N=4） | 无（纯结构） | §2 M1〔②-14/②-22〕 |
| m2 sm4_key_exp | 迭代折叠扩展（sbox+lmat，32 轮）、H/H²~H⁴、**rk 真 BRAM 双 bank（ram_style=block≈1 块 RAMB18/36+DO_REG）**、**装载通道发射 T-L1~T-L7**、C1/C2 数据保持 | ST_KEY_IDLE→EXPAND→H_CALC→H_POW→COMMIT→**LOAD**→IDLE；异常=换钥排队不丢 | §2 M2〔U-C/D-7/D-8/D-9〕 |
| m3 sm4_enc_core | **读出缓存（双 bank≈8k FF）**、32 级全展开流水（4 lane/级）、单级展开 sbox×4→lmat→rk XOR+**4:1 key-mux 按 sid（≈8k LUT 增量〔§3.3〕）**、解密=rk 倒序复用 | 无（纯流水） | §2 M3/§3.2/§3.3〔D-7〕 |
| m4 gcm_ctr | IV 96b×8（4 流×2 方向）、块计数 32b×2、J0={IV,1}、CTR={IV,2} 起 4 块/拍 {c..c+3}、超限 >2^32-2 块合规断言 | ST_CTR_IDLE→J0→RUN→OVF→IDLE | §2 M4〔答 4.3/答 1.8〕 |
| m5 ghash_core | **4 路 Mastrovito×3 级流水**、Y'=(X₁⊕Y)·H⁴⊕X₂·H³⊕X₃·H²⊕X₄·H、y_acc、Tag=GHASH⊕w_j0_enc、尾窗 ≤3 块暂存、AAD 8b 段界 | ST_GH_IDLE→AAD→DATA→LEN→FINAL→IDLE；异常= AAD_LEN=0(E3)/AAD>255B(err+E1) | §2 M5/§4.1~4.3〔D-7/D-8〕 |
| m6 gcm_ctl | TUSER 48b 解码（[0]SOP/[1]err/[3:2]SID/[39:4]PKT_LEN/[47:40]AAD_LEN）、入口检查（>64KB/err=1→REJ）、8b AAD 切段、包上下文 2 组、Tag 发射/比对、verify_fail 门控 | ST_CTL_IDLE→SOP→AAD→PAYLOAD→FLUSH→TAG/CMP→DONE→IDLE + **REJ/DROP/BYP** 三分支 | §2 M6〔U-1/D-7/D-8〕 |
| m7 gcm_axis_if | skid(2)、弹性 FIFO 深 8（槽位图示）、字节计数 36b、入口包长检查、旁路/GCM 2:1、**存转缓冲 64KB 环形（RAM 512b×1024+描述符 FIFO 16{起址/字节数/SID/结论/Tag}）**、Tag FIFO(4/8) | ST_OUT_IDLE→FILL→CHECK→DRAIN + **DISCARD（0 输出拍）** | §2 M7〔D-8/U-A〕 |
| m8 gcm_regs | 4B 对齐地址解码（0x000 全局/0x100+n×0x40 流上下文）、寄存器组、读 mux、保留地址读 0 | ST_LITE_IDLE→WR/RD→RESP→IDLE | §2 M8；映射冻结〔D-2026-12-07-1 A〕 |
| m9 gcm_cfg_cdc | 多比特握手（C1/C2）、双 FF（C3）、复位同步器（C4）、影子+双 FF（C5/C7/C8）、计数快照（C6） | ST_HS_IDLE→REQ→SYNC→ACK→IDLE（每握手通道） | §2 M9/§5〔③-7〕 |
| m10 gcm_err_obs | E1~E7 汇总、ERR_FLAG 粘滞位 W1C、32b 回绕计数器组（含 PERF_BYTE_CNT〔②-16〕）、ILA 预留 | 无（组合+计数） | §2 M10/ICD §5〔②-4/②-5〕 |

**M5/M7 实现中声明**：M5（ghash_core）、M7（gcm_axis_if）并行实现中，两图均以 microarch v0.3 为基线绘制并在图内注明「实现中，交付后结构偏差由经理安排勘误」。

---

## 5. 一致性自查与风险/待确认项

**自查结论**（`tools/check_drawio.py` 全量 PASS）：
1. 12 图 XML 良构可直接打开；坐标/尺寸/拐点 10 的整数倍（0 违例）；
2. 图元 ID 语义化唯一（dup=0、bad_id=0）；连线 100% 正交（orth=edges）；
3. 并行/多列结构镜像对称（ENC/DEC 列、M5 乘法器 4 列、M6 7 态链、arch_block 三列栅格均对 X=500 对称）；
4. 反馈/异常/CDC 线全虚线并走左右走廊，不穿框；文字带 wrap+内边距，连线标签白底；
5. 未新增未定义接口：IF-1~IF-10 与 ICD §1 逐一对应；内部信号名全部取自 microarch §2 端口表/decision_log 随访/naming_dictionary 词根。

**风险与待确认项（提请经理）**：
1. **M5/M7 实现中**：两图以 microarch v0.3 为基线；交付后若有结构偏差，按任务约定由经理安排勘误（图内已注明）。
2. **文档级不一致（已勘误闭环，D-2026-12-07-10）**：microarch v0.3/ICD §7 原「③-8 提案待签」字样——寄存器映射已于 2026-12-07 签字冻结（D-2026-12-07-1 A 项）；ICD 已勘误至 v0.5，microarch v0.3 已加全局勘误声明。框图「已冻结」标注与文档现一致。
3. **arch_microarch.drawio（v0.1 旧图）已废止留档**（D-2026-12-07-10）：M7~M10 旧模块名与命名词典 v1.2 冲突，内容由 arch_logic_m1~m10 逐模块逻辑图承接；文件保留不删，**不再维护、不作为交付基线**。
3. **词根入表建议**：图中「包描述符」相关连线采用中文描述（未造 `desc` 信号名）；`w_j0_enc` 由已入表词根 j0+enc 组合而成。若 RTL 实际命名引入 `desc`/`keystream` 等新词根，按 D-2026-12-07-4 流程先入 naming_dictionary 再使用。
4. **arch_microarch.drawio（v0.1 旧图）未更新**：仍用 M7~M10 旧名（axis_if/axi_lite_regs 等），本次不在交付清单内保留原状；如需三套图命名完全一致，建议下轮一并勘误或废止该图。
5. **T-L 装载时序契约 T-L1~T-L7 细目**：decision_log D-2026-12-07-9 提及契约固化于 M2 自审 §7，本图仅标注通道与握手信号（rk_load_*/o_rk_bank_sel），细目不展开，避免超源。
