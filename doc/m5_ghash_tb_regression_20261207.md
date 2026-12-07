# M5 ghash_core TB 与数值回归报告（TC-GCM-1，2026-12-07）

> 编制：小孙（仿真验证）｜环境：10.10.30.100 VCS V-2023.12-SP1（make run / regression / coverage / lint）
> 判据来源：doc/verification_matrix.md TC-GCM-1（GHASH 中间值 y 与 Tag 比对不一致数=0，≥4 向量）
> 期望值唯一来源：tools/golden/vectors/gcm_vectors_v0.txt（版本指纹 GmSSL 3.2.0 7c9f029…对账 PASS）〔§7.3〕

## 0. 结论

**TC-GCM-1：FAIL（GHASH_Y/Tag 不一致数 ≠ 0）—— RTL 缺陷 4 项（BUG-M5-A/B/C/D），
定位到行级，均有仿真证据；TB 基础设施（golden 解析/指纹/窗口模型/激励协议）经自证可信。
DEC 正反用例与 ST_GH_REJ 判据未达成（下游受 BUG-M5-B/C 污染，非独立缺陷）。
不改 RTL〔红线〕；本报告 + 缺陷单提交经理/设计（小刘）返修后重测。**

| 项 | 结果 |
|---|---|
| TB 交付 | `tb/unit/tb_unit_ghash_core.sv`（TC-GCM-1/DEC/REJ）、`tb/unit/tb_unit_ghash_tag.sv`（M2/M3/M5 联合链 Tag）、`tb/common/ghash_stream_pkg.sv`（激励打包+窗口模型）、`scripts/remote_ghash_m5.py`（上传/回归/覆盖率/归档） |
| 向量覆盖 | 16 条（GCM-D01..D12 定向 + GCM-R001..R004 随机；含 AAD 1/7/13B 非对齐、AAD 21B、尾块 17B/1B 非对齐）；sid 0..3 轮转覆盖 4 流 H 幂表 |
| golden 对账 | 文件格式自检（D1~D5）+ 版本指纹 PASS（log 首部 `[GOLDEN] golden_lib fingerprint OK`） |
| GHASH_Y 比对 | **不一致**（判据=0）。窗口观测点模型与 DUT 窗口行为一致（小向量全链逐块可观测），失配根因为下述 RTL 缺陷 |
| Tag 比对 | **不一致**（判据=0）。多数向量 o_tag_valid 缺失（200 拍超时），少数为跨包串扰的错误 Tag |
| DEC 正反 | FAIL（比对脉冲未出：w_tag_done_r 依赖 Tag 提交，被 BUG-M5-B/C 阻断） |
| ST_GH_REJ | 拒收路径本身行为符合预期（err→ST_GH_REJ 吞至 TLAST），但全量序列中受前包残留污染；独立成立性未能在干净上下文复核（受阻塞，见 §4） |
| 回归 | make regression 5 TB：**tb_unit_gcm_ctr PASS / 4 FAIL**（PASS 计数落盘归档 reg_*.log）。其中 tb_unit_ghash_core/tb_unit_ghash_tag FAIL = 本报告 §2 M5 缺陷；**tb_unit_sm4_key_exp/tb_unit_sm4_enc_core FAIL = 重要新发现**（见 §2.1，R-M2-3 补口后 KAT 首次复跑即挂，非 M5 范围，移交裁决）|
| lint | verilator --lint-only -sv -Wall RTL 0 报告（归档 lint_m5_ghash.log） |
| 覆盖率 | ghash_core/ghash_tag COV=1 + urg 归档（sim/logs/20261207_ghash/，D-2） |
| 联合链契约核对（PASS 项） | **M2→M5 H 供给成立**：o_h_we 1 拍脉冲、sid 正确、H 与 golden 逐字节一致（4/4：2677f46b…/1e9634b7…）；换钥全程 579 拍（EXPAND→H_CALC→LOAD→COMMIT 含 512 拍固定等待，T-L7 口径）；M3 o_j0_* 回收脉冲正常、按 sid 锁存 |

## 1. TB 结构与判据实现（自证可信度）

- 激励按 **ICD/接口契约**驱动：1 拍=4×128b，`[m*128 +: 128]=块 m`、块内 byte0=[127:120]；
  `i_blk_adv` 保持至 `o_blk_ready`（拍中采样 #1 规避竞争），防挂死 3000 拍护栏；
  TUSER：SOP/err/SID/PKT_LEN(=AAD+载荷〔D-7〕)/AAD_LEN；Y 初值=0。
- 期望值全部取 golden 字段（GHASH_Y 逐块、TAG、H、KS）；GHASH_Y 可观测点由 TB 侧窗口模型
  （`ghash_window_ends`，右对齐/不跨段/≤4 块，与 RTL 窗口发射判定同构）选出；
  4 路窗口结构仅在窗口末暴露 y（Y 链 3 级回环 II=3），小向量（1 块窗）逐块全可观测——如实记录。
- Tag 路径核对：i_j0_enc 插槽送激励=KS 第 1 块（golden 字段），断言
  `o_tag_calc == GHASH_Y_last ⊕ KS1`；E_K(J0) 真值链路由 tb_unit_ghash_tag（M3 o_j0_* 供给）核对。
- 观测点数量自检：o_y_acc 变化序列长度必须等于窗口数（否则报错），杜绝"空比对"误判 PASS。
- 诊断设施：`+REV_PACK=1`（反向 lane 打包补偿）、`+VEC_ONLY=<ID>`、`+DBG=1`（DUT 内部状态打印，
  仅缺陷定位用，不参与判定）。

## 2. 缺陷单（RTL，ghash_core.sv；建议修复人：小刘）

### BUG-M5-A（块 lane 映射反序）｜严重度：高｜【状态：OPEN→FIXED（小豪，2026-12-07，修复记录 §6.1）】
- 位置：`ghash_core.sv:246-249`（`i_blk_data[(3-m)*128 + (15-b)*8 +: 8]`，由 `i_blk_valid[m]` 门控）。
- 问题：块 m 从 **lane(3-m)** 取字节，与接口契约/自审 §4「[0*128 +: 128]=块 0（与 M3/M4 同）」矛盾。
- 证据：GCM-D01 按 ICD 驱动（块 0@lane0，mask=0001）：DUT 从空 lane3 取数，AAD/CT 块全 0，
  o_y_acc 全程 0（y 变化序列=0，dbg2 log line 260）；+REV_PACK=1 后块流可见（y 非 0）→ 定位确证。
- 影响：尾拍（mask≠4'b1111）读到空 lane=0；满 4 lane 时块序反序 → GHASH 全错。
- 建议修复方向：取数下标改 `m*128`（与掩码语义一致），或（若反序为本意）同步修订契约并全链改 M3/M4/TB 口径——须设计门裁决。

### BUG-M5-B（SOP 拍字节消费与计数器/暂存提交不一致）｜严重度：高｜【状态：OPEN→FIXED（小豪，2026-12-07，修复记录 §6.2）】
- 位置：`ghash_core.sv:234-237`（rep 组合按 tuser 全值起算并消费 SOP 拍字节）vs `:525-533`
  （ST_GH_IDLE 分支 `w_aad_left <= i_tuser[47:40]`、`w_data_left <= PKT_LEN-AAD_LEN` 按 **原值** 装载；
  `w_carry_blk/w_carry_cnt` 未提交），同时 `:593-602` 该拍 rep 成块已入窗口组装（w_beat_use=1）。
- 证据：GCM-D01 DBG（line 260）：拍消费后 `aad_l=1 data_l=1`（未递减）而 `asm=2`（A/C 块已入组装）；
  GCM-D04 DBG（line 714-715）：beat0 后 `aad_l=16 data_l=64`（回满），beat1 的密文字节被当作 AAD 二次切分（`rep_n=1`、`data_l=64` 残留）。
- 影响：所有 ≥2 拍包的段切分错位/字节重复；与 BUG-M5-C 叠加产生跨包串扰。
- 建议修复方向：IDLE 分支提交 `v_aad_left/v_data_left/v_carry/v_cnt`（rep 递减后值），或 SOP 拍不进 rep（二选一，需保持契约"1 拍=4 块推进消费"）。

### BUG-M5-C（长度块收口依赖"下一拍"，单拍包死锁）｜严重度：高｜【状态：OPEN→FIXED（小豪，2026-12-07，修复记录 §6.3）】
- 位置：`ghash_core.sv:284`（长度块发射条件含 `w_state != ST_GH_IDLE`，SOP 单拍包被跳过）；
  `:546-557`（AAD/DATA→LEN 迁移在 `if (i_blk_adv && o_blk_ready)` 内，无拍不迁移）；
  Tag 提交在 ST_GH_FINAL（`:565-573`）等待 `w_s2_last`，但 FSM 到不了 FINAL。
- 证据：单拍包（GCM-D01/D02/D03/D05/D07/D10 等）o_tag_valid 200 拍超时（第一轮 log）；
  多拍包（GCM-D04）DBG 显示 beat1（tlast=1）后 `data_l=64` 残留、FSM 停在 DATA、无 Tag。
  全量回归中后续包的拍被前包残留状态吞掉 → 交替出现"错误 Tag/无 Tag"（第一轮 log D02/D04/D06/D08/D11 的 Tag 实为前包残流产物，值与本包期望不符）。
- 影响：包无法独立收口；多包序列互相污染；DEC 比对（w_tag_done_r）永不置位。
- 建议修复方向：长度块发射/收口迁移与拍解耦（计数耗尽+tlast 见过即在无拍周期收口），或契约明确"包尾后需 1 拍 flush"并由 M6 保证（后者为接口语义变更，须裁决）。

### BUG-M5-D（成块发射重复追加当前字节，尾块左补零）｜严重度：高｜【状态：OPEN→FIXED（小豪，2026-12-07，修复记录 §6.4）】
- 位置：`ghash_core.sv:252/255` 与 `:267/270`：`v_carry = {v_carry[BLK_W-9:0], v_bdata};` 之后
  `w_rep_blk[..] = {v_carry[BLK_W-9:0], v_bdata};` —— 当前字节被追加两次：成块=丢最旧字节+重复最新字节；
  尾块变为**左补零**（b0 落块内低位），违反 expected_file_format §3.1「尾块右补零」。
- 证据：+REV_PACK=1（排除 lane 因素）后：
  GCM-D07（AAD/CT 均 16B 整块）y1/y2 仍失配（line 719-720，exp=cd13f8fb… act=e60170ab…）——
  整块下 append-once 语义本应全对，失配即证重复追加（{b1..b15,b15}）；
  GCM-D01（1B 尾块）y1 失配（line 489，exp=670a4f7f… act=766ea3e1…）——尾块字节位置错。
- 影响：所有 GHASH 块内容错误（丢 1 字节+重 1 字节/尾块移位），GHASH_Y/Tag 全错。
- 建议修复方向：发射表达式改用追加后的 `v_carry`（即 `w_rep_blk[..] = v_carry;`）并处理尾块右对齐
  （发射前左移 `8*(16-v_cnt-1)` 或等价），回归 golden GHASH_Y。

> 附：`i_blk_valid` 掩码尾拍语义（mask 低位=块 0）与 BUG-M5-A 一并修复后，需重跑本 TB 全量确认。

### 2.1 回归新发现：M2/M3 KAT 在 R-M5 H 补口后首次复跑即 FAIL（移交项，非 M5 范围）
- 现象（reg_tb_unit_sm4_key_exp / reg_tb_unit_sm4_enc_core.log）：RK 比对大量
  `act=xxxxxxxx`、`o_key_ack/o_rk_valid/o_rk_bank_sel` 超时（旧守卫 200 拍）、
  "bank flip not atomic"；TC-KEY-1 mismatch=3937、TC-ALG-1A/1B 失配。
- 根因线索（与 M5 联合链实测互证）：R-M2-3 补口给 M2 插入 ST_KEY_H_CALC 且 COMMIT
  固定等待 512 拍（自审 §5）；tb_unit_ghash_tag 实测换钥全程 **579 拍** > 旧 KAT TB
  守卫 200 拍 → 守卫超时 + 未 commit 读旧 bank 出 X。**该补口仅有 lint 证据、未复跑 KAT
  回归**（自审 §5 只列 vlogan/verilator）。
- 处置建议：① 旧 KAT TB 守卫放宽至 ≥1500 拍（TB 侧适配）后复跑定性；② 若仍 FAIL 则按
  M2 RTL 缺陷处理；③ M2 侧需补 R-M2-3 的 KAT 回归签核证据。归责：M2 负责人（小刘）/验证（小孙），请经理裁决。

## 3. 证据清单（归档 sim/logs/20261207_ghash/，tgz 已回传本地同路径）

| 证据 | 内容 |
|---|---|
| simv_tb_unit_ghash_core.log / vcs_*.log | TC-GCM-1 16 向量逐条 PASS/FAIL + 错误计数 + 首个不匹配位置（FIRST_MISMATCH）|
| simv_tb_unit_ghash_tag.log | M2/M3/M5 联合链：H 供给（o_h_we/H 值比对）、E_K(J0) 回收脉冲、Tag 比对 |
| reg_tb_unit_*.log ×5 | make regression 回归汇总（3 PASS / 2 FAIL，PASS 计数落盘）|
| lint_m5_ghash.log | verilator --lint-only -sv -Wall RTL 0 |
| urg_tb_unit_ghash_core/、urg_tb_unit_ghash_tag/ | 覆盖率报告（line/cond/branch/fsm/tgl）|
| sim/logs/remote_run_ghash_phase1.log、remote_dbg*_ghash.log | 回归与缺陷定位原始控制台（DBG 状态打印）|

## 4. 已尝试与过程记录

1. TB 按契约先跑 16 向量全量（第 1 轮）：y 比对时序缺陷（比对早于流水排空）→ 自修：等 o_tag_valid 锚点后再比对；观测点数量自检使问题显式化而非静默 PASS。
2. 静态走读先疑 4 处（A/B/C/D），为避免误报全部转成仿真判据：
   - `+VEC_ONLY` 单向量隔离（排除跨包污染）；
   - `+DBG` 打印拍消费后的 DUT 计数器/组装状态（证实 B）；
   - `+REV_PACK` 反向 lane 补偿（证实 A；并把 lane 因素从块内容失配中剥离，实证 D）。
3. 失败 2 次即停原则：两次失败均为 TB 自身语法/时序问题（begin/end 配平、比对过早），修复后重跑，未原样重试；RTL 失配未做任何"改期望值迁就 DUT"的动作〔§7.3 红线〕。

## 5. 风险与未决项

- **R-M5-1 吞吐结构（A/B/C）裁决未落**：本 TB 按功能判据先行；吞吐类激励（单/多流聚合、背靠背节流）已留扩展点（send_packet/bead 参数化），裁决后补。
- DEC 比对正反与 ST_GH_REJ 的独立成立性被 BUG-M5-B/C 阻断，返修后需重测（TC-GCM-1-DEC/-REJ 用例已就绪）。
- 观测口径：4 路窗口结构下窗口内逐块 y 不可观测（Y 链 II=3），GHASH_Y 比对点=窗口末块；
  16 向量合计比对点 6+（小向量全链）；返修后比对点覆盖随窗口分布记录在日志 [VEC] 行。
- tb_unit_ghash_tag 的 E_K(J0) 时序对齐（R-6 方案①）验证受同一缺陷阻断，用例已就绪待重测。
- 期望 Tag 迟到边界 R-M5-4（单包上下文）：DEC 迟到用例已含 5 拍延迟场景，更深边界待返修后补。

---

## 6. 修复记录（小豪，RTL 设计，2026-12-07；交叉验证人：小刘〔M6 完成后执行〕）

> 修复对象：`rtl/ghash_core/ghash_core.sv`（唯一改动文件；TB/golden/M2/M3/M6 零触碰，
> 期望值零改动；契约/接口/命名冻结〔词典 v1.4〕零触碰，II=3 结构不动〔D-2026-12-07-12〕）。
> 自证：scripts/remote_ghash_m5_fix_selfproof.py（10.10.30.100，VCS V-2023.12-SP1），
> 证据归档 **sim/logs/20261207_m5_fix/**（tgz 回传本地同路径；服务器同路径）。

### 6.1 BUG-M5-A —— FIXED
- diff（重装字节取数 1 行，原 :249）：
  `v_bdata = i_blk_data[(3-m)*128 + (15-b)*8 +: 8];` → `v_bdata = i_blk_data[m*128 + (15-b)*8 +: 8];`
  （lane 下标 (3-m)→m，对齐契约「[0*128 +: 128]=块 0」；掩码低位=块 0 语义不变。）
- 自证：+VEC_ONLY=GCM-D01（mask=0001，块0@lane0）y 观测点 3/3 exp=act
  （670a4f7f…/4d4cd030…/2af0b60a…，修复前 y 恒 0）——log：`simv_fix_GCM-D01.log`。

### 6.2 BUG-M5-B —— FIXED
- diff（FSM ST_GH_IDLE 分支提交，原 :525-533）：`w_aad_left/w_data_left <= i_tuser 原值`
  → `<= v_aad_left/v_data_left`（rep 递减后值），并补交 `w_carry_blk/w_carry_cnt <= v_carry/v_cnt`、
  `w_len_blk <= v_len_blk`、`w_len_emit_r <= w_rep_len_emit`（原式四项均未提交/SOP 拍字节被二次切分）。
- 自证：GCM-D04（2 拍包，AAD 16/PT 64）y 观测点 {0,4,5} 3/3 exp=act、Tag PASS；
  GCM-R002（3 拍包，AAD 8/PT 121，跨段 carry）y_mism=0——log：`simv_fix_GCM-D04.log`、`simv_fix_full.log`。

### 6.3 BUG-M5-C —— FIXED（6 处 diff）
1. 长度块发射门控（原 :284-291）：`!w_len_emit_r && (w_state != ST_GH_IDLE) && (w_state != ST_GH_FINAL)`
   → 状态白名单 `(AAD/DATA/IDLE-SOP 非 err)`；tlast 项 IDLE 只认本拍 `i_tlast`（w_tlast_r 为上包残留）；
   发射值 `w_len_blk` → `v_len_blk`（IDLE SOP 拍由 TUSER 现算，w_len_blk 为上包残留）。
2. IDLE 分支单拍包收口（原 :533）：`w_state <= ST_GH_AAD` → 计数耗尽 && i_tlast && v_cnt=0 时
   `w_state <= ST_GH_LEN`（原式单拍包停在 AAD 等下一拍 → 死等无 Tag）。
3. `o_blk_ready` 增 `w_state != ST_GH_LEN` 门（收口拍反压，防吞下一包首拍→跨包串扰）。
4. IDLE err 分支（原 :519-521）：单拍 err 包（SOP+TLAST 同拍）直接回 IDLE；原式一律进 ST_GH_REJ
   → REJ 退出需再见 TLAST → 吞掉下一包（TC-GCM-1-REJ-RECOVERY 实证，修复后 PASS）。
5. 末窗标记链（新增 `w_rep_pkt_last`/`w_asm_pkt_last` 组装镜像）：`w_r0_last` 改取**包末块**标记
   （原式取段尾标记 `w_asm_last` → Tag 在首个段尾窗被错窗提交，多窗包必错；语义对齐 :565「末窗 S3 提交」）。
6. FINAL→IDLE 清 `w_len_emit_r`（防本包残留标志挡下包单拍收口）。
- 自证：单拍包 D01/D02/D03/D05/D07/D10 Tag 全出且 PASS；多窗段尾包 D09（观测点 {3,7,11,12}）Tag PASS；
  REJ 含恢复核对 PASS——log：`simv_fix_full.log`。

### 6.4 BUG-M5-D —— FIXED
- diff（AAD/密文段成块发射各 1 行，原 :255/:270）：
  `w_rep_blk[w_rep_n] = {v_carry[BLK_W-9:0], v_bdata};` → `w_rep_blk[w_rep_n] = v_carry << {(4'd15 - v_cnt[3:0]), 3'b000};`
  （append-once：发射追加后的 v_carry；尾块右补零 = 左移 8*(15-v_cnt)，满块移 0〔期望格式 §3.1〕。）
- 自证：GCM-D07（AAD/CT 均 16B 整块）y1=cd13f8fb… exp=act（修复前 act=e60170ab…）；
  GCM-D01（1B 尾块）y1=670a4f7f… exp=act（修复前 act=766ea3e1…）——log：`simv_fix_GCM-D07.log`、`simv_fix_GCM-D01.log`。

### 6.5 附带修复（B/C 验收边界，容量上界，逐条可追溯）
- rep/asm 批次容量原注释「≤5」不成立：R001（AAD 52/PT 73）收口拍 = 5 字节块+长度块 = **6 块**；
  且 asm 无段尾标记、不足 4 块的残留（≤3）不可成窗 → 下一拍 `asm+rep>阈值` 反压**死锁**
  （R002 beat1 实测 o_blk_ready 3000 拍未就绪）。修正：
  - `w_rep_*` 数组 [0:4]→[0:5]（rep 上界 6：64B 拍段界拆分 ≤5 字节块 + 长度块）；
  - `w_asm_*` 数组 [0:5]→[0:8]、`w_asm_cnt` 3→4 位、反压阈值 ≤5→≤9（=残留 3 + rep 6）；
  - 弹出循环上界 5→8、写索引/比较 4 位化（lint WIDTH 清零）。
- 归属：BUG-M5-B/C「按实际消耗提交 / 单拍包必须可达 Tag / 无跨包串扰」在全 16 向量集上成立的必要边界。

### 6.6 自证汇总（第 3 轮终态，2026-12-07 20:14）
| 项 | 判据 | 结果 | 证据 |
|---|---|---|---|
| vlogan 编译 | error=0 | ✅ VLOGAN_EXIT=0，Error-[=0（唯一 Warning-[LNX_OS_VERUN]=工具环境提示） | sim/vlogan_m5/vlogan_m5.log |
| verilator lint | UNDRIVEN=0/UNUSED=0/%Warning=0 | ✅ 全 0，VERILATOR_EXIT=0 | sim/vlogan_m5/lint_ghash_core.log |
| +VEC_ONLY=GCM-D01 | mismatch=0 | ✅ PASS (y_mism=0 tag_mism=0) | simv_fix_GCM-D01.log |
| +VEC_ONLY=GCM-D04 | mismatch=0 | ✅ PASS (y_mism=0 tag_mism=0) | simv_fix_GCM-D04.log |
| +VEC_ONLY=GCM-D07 | mismatch=0 | ✅ PASS (y_mism=0 tag_mism=0) | simv_fix_GCM-D07.log |
| 全量 16 向量（预检） | 判据=0 | ✅ GHASH_Y 比对点=68 不一致=0、Tag 不一致=0 | simv_fix_full.log |
| TC-GCM-1-REJ（含恢复） | mismatch=0 | ✅ PASS | simv_fix_full.log |
| TC-GCM-1-DEC | mismatch=0 | ⚠️ 仅 DEC-EARLY FAIL——**TB 期望值表达式缺陷**（见 §6.7），RTL 迟到比对 16 组全 PASS、TAMPER/NONE PASS、早到比对脉冲时序正确（pulse_cnt=1） | simv_fix_full.log |

### 6.7 移交项（TB 侧，红线不改 TB，请小孙处置）
- **TB-DEC-EXP（新，建议小孙修复）**：`tb/unit/tb_unit_ghash_core.sv:484`（DEC-EARLY）与 `:504`（DEC-NEG）
  期望值表达式 `bytes_to_blk(v.ghash_y, v.ghash_y_n - 1)` —— `bytes_to_blk` 的 off 是**字节偏移**
  （ghash_stream_pkg.sv:26），应为 `y_entry(v.ghash_y, v.ghash_y_n - 1)`（= `bytes_to_blk(q, idx*16)`，
  ghash_stream_pkg.sv:35-37）。D07 ghash_y_n=3：现取字节 2..17（错误）vs 应取字节 32..47。
  DEC-NEG 为负用例（期望 match=0）歪打正着 PASS。该用例此前被 BUG-M5-B/C 阻断从未执行，故未暴露。
  RTL 侧证据（比对路径正确）：16 组向量内迟到 DEC+（run_vector:372）全 PASS；早到场景比对脉冲恰 1 个
  且在双就绪后 1 拍内出现。修 TB 表达式后 DEC 预期转 PASS。
- 回归（make regression 5 TB）由小孙复跑（本记录仅 tb_unit_ghash_core 自证；tb_unit_ghash_tag 联合链
  待回归确认）；M2/M3 KAT FAIL（§2.1）不在本次修复范围（M2 负责人/经理裁决项）。
