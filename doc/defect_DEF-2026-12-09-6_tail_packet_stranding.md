# 缺陷单 DEF-2026-12-09-6：GCM 域尾包滞留（p8 描述符静默丢弃）

- 发现：性能复测（2026-12-09，sim/logs/20261209_tp_final/）｜定位：小刘（D-2026-12-09-24）
- 状态：OPEN（定案 C1-a∗C1-b + 双修已落地、双门绿，待统一复测关闭）
- 严重度：高（阻塞 TP-MEAS 出数=性能交付）

## 1. 现象

GCM 模式 PPS=2：8 包入 **7 包出**、恰好滞留 1 包（1024 拍）后永久冻结；A 相位不收口（TB `wait(enc_out_beats>=exp_beats)` 合法等待），TP-MEAS 不出。FIXED/RANDOM 同症状。

## 2. 定位结论（cover 逐包对账）

- M6 全 8 包 GHASH/Tag 收口（:1064=8）、全部 res 拍已入 M7 缓冲（:1068=4111 对账吻合）→ 数据在库；
- tag 口仅交付 7（sid≠0 恰 5=p1..p7）→ **p8 描述符未走 deq**；
- 唯一静默路径 = `w_rd_enc_discard`（gcm_axis_if.sv:758-760，pass_ok=false 即 concl=0 或 words=0）→ ST_OUT_DISCARD 整包吞掉；
- 交付时序模型：out_TLAST(n)=in_TLAST(n)+1057 拍（1024 输出突发+33 流水），p1..p7 全满足。

## 3. 两候选根因（差 1 拍分辨）

| # | 候选 | 行级 | 处置归属 |
|---|---|---|---|
| ① | E2 口径错位：M7 嵌入字节计数≠w_cur_plen → w_bf_drop → o_res_concl=0 + :410 w_cur_drop 粘滞跨包残留 | gcm_ctl.sv:234-236/:410/:627-629 | 查 ICD §3 TUSER.PKT_LEN 与嵌入计数口径——**涉契约，口径裁决走用户（变更登记）** |
| ② | desc 未 push=CHECK 空洞家族（TLAST 拍落 CHECK 拍丢 FILL→CHECK 转移） | gcm_axis_if.sv:876-879/:1244-1246 | 并入 DEF-2026-12-09-3 合批 |

## 4. 分辨方案

TP_PROBE 复跑（小豪 DEF-3 修复落地后同编译窗口，小孙执行）：看 p8 的 `[PDESC-ENC] push/concl` 与 `[PDEC] disc`——concl=0→候选①；desc 未 push→候选②。

## 5. 改进建议（采纳）

**discard 路径上报 M10 错误观测计数**——现静默吞包不可观测=验收盲区；建议与本单修复合批或入验证门收口前改进建议单。

## 6. 记录

- 2026-12-09 小刘只读定位（D-2026-12-09-24）；1 拍分辨待执行。
- 2026-12-10 小孙一拍分辨执行完毕（D-2026-12-10-1，sim/logs/20261210_tb_fix_probe/，+TP_PROBE GCM PPS=2 测）。
- 关闭判据：8 入 8 包出 + TP-MEAS 正常输出 + （若①）口径变更登记闭环。

## 7. 分辨结论（2026-12-10，小孙）

**定案：候选（desc 未 push）**；候选①（E2 口径错位 gcm_ctl:234）**排除**。证据（def3_probe_gcm.log）：
1. `[DEF6-DESC]` 仅 n=1..7、`[PDESC-ENC]` 最大 pkt=6 → **p8（pkt=7）desc 从未 push**（判据：desc 未 push→候选②）；
2. `[DEF6-E2]` 全程 **0 命中**、已 push 7 desc  **concl=1** → 选①双证排除（concl=0 不存在）；
3. `[DEF6-DISC]`（ENC）=0 → p8 非 discard 径吞包，desc 本未建立。
**机制细化（修正定位方向）**：`[PWR-ENC] pkt=7 SOP cyc=43538`（仅 1 拍受理）后**无 pkt=7 TLAST**——1023 卡在 M6→M7 res 发射链（写口 ready/owner/used 均有余量、in_beats=8192 全入），非 CHECK 拍吞 TLAST 签名（那会 1024 全受理但登记丢失）；断点向 DEF-2026-12-09-1 余域（M6 费/发射链）收敛，请复核定性后更新 §3 归属。
**顺带新线索**：DEC 侧 7 desc 全部 **concl=0→discard**（[DEF6-DDESC]/[DEF6-DDISC] n=1..7 pass_ok=0）→ GCM 域 DEC 零输出机制=concl=0 丢弃，疑 E2 族在 DEC 存活（待补 u_ctl_dec.w_e2_hit 点）。

## 8. DEC 域（案 B）修复与 E3/E4 闭证（2026-12-10，小孙，D-2026-12-10-5 案 B）

范围：仅改 tb/feature/tb_tp_measure.sv（判据/期望值/XOR 零改动；RTL 只读，服务器 md5 与本地一致 gcm_ctl=941fad58/gcm_axis_if=a41b5c7e/top=bc1a7bcd）。

1. **TB 修复（激励真实性）**：M7 出口 TUSER.AAD_LEN=0 为契约（ICD §3:122），DEC 输入 AAD_LEN 属上游/TB 义务——回环捕获 SOP 拍按 TB 发包记录（per-SID 列 `aad_rec_q`，gen_one_pkt 记录、非 DUT 内部信号）补 `[47:40]`=16B；PKT_LEN/SID/err/SOP 字段口径不动。
2. **E3 闭证**（`u_ctl_dec.w_j_e3/w_e3_r`，命中=SOP 受理拍限定 gcm_ctl:383/:402——w_j_e3 为组合比较、空闲拍恒 1，不限定即启动噪声）：修前 **e3_hit=7**（cyc 10570..43540，一包一拍）+ e3r=7 拍 → 全包 ST_CTL_DROP、dec_done=0；修后 **e3_hit=0/e3r=0**。E3→DROP 闭证成立，案 B 根因确认修复。
3. **新证据（残余第二丢弃源）**：修后 `[DEC-SOP]` 判决全 0（alen=16 生效，rej/e1z/e3/e5/byp 全 0），但 `[DEC-E4]`×6（每包尾一拍，cyc 16723..43540）→ E4 Tag 比对失败 → w_cur_drop → desc **concl=0×6** → 全包丢弃 → **dec_done 仍=0**。E2 排除（d_e2=0）。
4. **§7 衔接与勘误**：(a) §7「PWR-ENC 仅 1 受理」系探针静默误读——[PWR-ENC] 仅打 SOP/TLAST 两点、中间拍静默 `pr_enc_words++`，受理拍数以 TLAST 行 real_words 为准（TB 探针口径注释已修正）；(b) §7「疑 E2 族在 DEC 活」修正为 **E4 Tag 比对失败**（d_e2=0/d_e4=6）。
5. **移交**：E4 mismatch 根因（DEC Tag 计算 vs 回环 Tag 配对/序，或 DEF-2026-12-09-5 J0 重触发族）不在本轮 TB 单点范围，请小豪/小刘定位；「dec_done>0」达成待 E4 闭环后复测。
证据归档：sim/logs/20261210_dec_fix/（dec_fix_pre/post/post2 + *_probe.log、remote_dec_fix.py、RUN_SUMMARY.md）。


## 9. E4 修复 P1（2026-12-10，小豪，D-2026-12-10-8 派单，续 E4 定位）

- 根因（sim/logs/20261210_dec_fix/e4_locate_xiaohao.md §3①，成立）：ghash_core 期望 Tag 单寄存器 w_tag_exp_r/w_tag_exp_v **盲覆写无 SID**（原 :555-558）+ 双就绪按到达序一次性配对（:643-648）→ exp 先到时 **calc k 与 tag k+1 错位配对**（off-by-one）。
- 修复实现（**只改 rtl/ghash_core/ghash_core.sv**，28 行 diff；gcm_ctl/gcm_axis_if/tb 零改动）：**按包序 FIFO 化锁存**——exp 到达序压入、比对包序弹出（w_exp_rd_ptr 递增）⇒ calc k↔tag k；深度 8（=M7 DEC exp-FIFO 深度〔microarch M7 缓冲④〕，≥ exp 在途上限；实测最大队长 2）。**选型说明**：按 sid 锁存（仿 w_j0_enc:549）需新增 i_tag_exp_sid 输入口（M5 无 exp-sid 口，top:702/:795 o_tag_exp_sid 空接）＝接口级改动，故取 FIFO 替代（不动顶层接线，派单"选实现最简且不动顶层接线者"）。行号（修后）：声明 :205-214、复位 :481-483、压入/计数 :562-568、比对弹出 :653-657。
- 契约保持：calc/exp 双就绪后 1~2 拍 o_tag_match_valid 脉冲、比对读口=FIFO 头（w_tag_exp_r/w_tag_exp_v 组合视图，时序与原一致）；ENC 侧无 exp 不触发不变。
- 双门（remote_vlogan_check_m5.py，10.10.30.100 VCS V-2023.12-SP1；remote_vlogan_check_m6.py 不覆盖 ghash_core，故取 M5 门=编译+lint 双门）：vlogan **EXIT=0**（log 内 "Errors=1" 为 LNX_OS_VERUN 环境告警正文词误计）；verilator lint ghash_core **UNDRIVEN=0/UNUSED=0/%Warning=0**（sm4_key_exp 同 0）。
- 自证推演（7 包 exp 到达序 vs calc 配对；时间戳基线 dec_fix_post2_probe.log）：
  | calc 比对拍 | 修后 FIFO 队列（到达序） | 弹出 | 修后配对 | 修前配对 |
  |---|---|---|---|---|
  | calc0@16723 | [tag0@10565, tag1@14705] | tag0 | **calc0↔tag0 ✓** | calc0↔tag1 ✗（tag0 被覆写丢失） |
  | calc1@20884 | [tag1, tag2@20878] | tag1 | **calc1↔tag1 ✓** | calc1↔tag2 ✗ |
  | calc2@27057 | [tag2, tag3@27051] | tag2 | **calc2↔tag2 ✓** | calc2↔tag3 ✗ |
  | calc3@33212 | [tag3, tag4@33192] | tag3 | **calc3↔tag3 ✓** | calc3↔tag4 ✗ |
  | calc4@39367 | [tag4, tag5@37361] | tag4 | **calc4↔tag4 ✓** | calc4↔tag5 ✗ |
  | calc5@43540 | [tag5, tag6@43534] | tag5 | **calc5↔tag5 ✓** | calc5↔tag6 ✗ |
  | calc6@尾拍 | [tag6] | tag6 | **calc6↔tag6 ✓，第 7 包收口不滞留** | 无比对→ST_CTL_CMP 永等滞留 |
  最大队长 2≤8 无溢出；修前 6 失配+第 7 包滞留（off-by-one 指纹）→ 修后 7 包全正确配对、无滞留。预测闭环判据（待 P2 合批后复测）：dec_done=7、[DEC-E4]=0、第 7 包不滞留、join 不挂。
- 残余风险：① **P2 未修**（gcm_ctl:593 o_exp_tag_ready 恒 1）——上游无节拍灌入 >8 exp 时 FIFO 满**丢新**（保旧序不覆写，仍会断供错配；系统级反压归 P2/P3 合批）；② w_tag_done_r 单挂起位：exp 迟到超 1 包时长且下一 calc 先提交仍会覆写 o_tag_calc（PDEC inflight=1 下不触发，留观，与 E4 定位 §5 险 2 同项）；③ TB-DEC-PAIR 孤儿期望链行为不变（包序 FIFO 对孤儿 exp 与原盲覆写同效，仍为 TB 侧契约问题，旧裁决"TB 缺陷"复议归经理）。

## 10. 定案与修复（2026-12-10，小刘，D-2026-12-10-6 事 1/2）

### 10.1 判别探针（1 点判别，自有探针流程，TB 零改动）
`ifdef DEF6B_PROBE` 临时块打点于 gcm_ctl.sv（HB 周期 2000 拍采 w_bf_cnt/w_ks_cnt/w_head_need/w_wr_enc_words_cnt（层级引用）+ 事件 SOP/PKS/TLA/TLP/KSD/ADVZ），跑毕整体删除；GCM PPS=2 短测复现 DEF-6。证据：sim/logs/20261210_def6b_probe/（tp_def6b_probe.log）。

**判别（C1 系定案，C2 排除）**：p8 滞留稳态 `bf=25 ks=16 need=64 wrw=999`（words=999<1024、TLAST 未达写口≠C2 的 1024）；算术闭合：p8 入账 1024 组−被清 25 组=999×64=63936B，beat1..999 消费 48+998×64=63920B，残 16B（=alen）<64=beat1000 need ⇒ 冻结，与探针逐项吻合。
- **C1-a 实锤**（:833-835 前包清零竞态，直接冻结因）：`[D6P-TLP] cyc=43533 ... ksp_d=25`——p7 包尾收口清零拍，p8（SOP@43356）已入账 **25 组**被整段吞掉；
- **C1-b 实锤**（:729 sid 滤波丢在途组，上游因）：`[D6P-KSD]` **25 次**丢组（包界 3/5/3/3/3/5/3）——收口包尾组回流被丢，各包包尾靠“借用下一包组”才收口（错字节，GCM XOR 尾部失配隐患），并把 p7 的 TLP 拖后约 361 拍，放大 C1-a 清零量至 25 组；
- **C1-c 排除**：`[D6P-ADVZ]=0`、advin=advout=8192 全发；`w_adv_last_q2` 域无关（M4 gcm_ctr 不消费 i_blk_last）。

**口径修正（同步小孙）**：「p8 仅 1 拍受理」系探针仅打 SOP/TLAST 两点的静默误读——实测 p8 全 1024 拍受理（TLA@49491）、res 侧 999 拍出、卡 beat1000 起 25 拍。

### 10.2 修复（仅 gcm_ctl.sv，最小 diff）
1. **C1-b**（:729）：M3 回流带记录 sid，放行「当前包 **或** BF 队头在排包」（w_bf_sid[w_bf_rp]，BF 空不放行防收口后残渣回流）——串行 FSM 下回流序=BF 写序=消费序，恒对齐；
2. **C1-a**（:833-835）：清零改「**在途组入账后再清**」——SOP epoch 给 BF 拍打标（w_bf_ep），w_ks_keep 计数 epoch≠队头的已入账组；收口拍仅丢残留 R=cnt−keep（rp=新组起点、cnt=keep、wp 随写口）。keep=0（下一包未入账）**退化为原全清语义**。

### 10.3 自证推演（p8 TLAST 拍逐拍表；修后不跑仿真，统一复测小孙执行）

| 拍序（cyc，实测锚点+推演） | 事件 | ks_cnt | wp/rp | 判定 |
|---|---|---|---|---|
| 43359/43365/43371 | p7 尾组 #1022-1024 回流 | — | — | 修后按 w_bf_sid 队头 sid **放行入账**（修前 KSD 丢） |
| ~43360/43366/43372 | p7 beat1022/1023/1024 弹出（吃自己的尾组） | 80→16 | 递增 | 不再借用 p8 组；**TLP 提前至 ~43372**（修前 43533） |
| 43372（TLP，case B） | 包尾清零：keep=0（p8 首组 43391 才回） | 0 | rp=wp_end | 全清=旧语义（**DEF-4 ② 包尾场景逐拍等价**） |
| 43391+6k（k=1..1024） | p8 组 #1..#1024 逐组入账 | +64/组 | wp+64 | 无丢组（C1-b 修）/无清除吞（C1-a 修） |
| ~49530（beat1024） | p8 TLAST 弹出：pushed 65536−consumed 65520 | 80→16 | — | **words=1024 到写口→desc push→8 包出** |
| 49531（p8 TLP，case B） | 全清收口 | 0 | — | TP-MEAS 可出数（远早于 50ms 超时） |

竞态窗（case A，TLP 被 i_res_tready 反压拖后、下一包组已入账）不变量：keep=下一包入账字节 ⇒ 清零后 rp=其组起点、cnt=keep，**在途组保留零丢失**；同拍 push（DEF-4 ①域）：rp=wp、cnt=64、wp+64 与原逐拍一致。

### 10.4 双门
vlogan（remote_vlogan_check_m6.py）EXIT=0、Error=0（sim/vlogan_m6/vlogan_m6.log）；verilator lint（remote_lint_check_m6.py）EXIT=0、UNDRIVEN/UNUSED/WARN 全 0（sim/vlogan_m6/lint_gcm_ctl.log）。探针块已整体删除，交付 diff=修复本体。


## 12. E4 二分结论（2026-12-10，小刘，D-2026-12-10-15 只读定位+TB 对拍探针）

背景：E4 P1（exp-tag 按包序 FIFO 化锁存）后 DEC 仍全失配但签名变化（旧=6 失配+1 滞留 → 新=全失配、无滞留）。本轮激励=多流交错（N=4 流，sid 序 0,3,2,1，PPS=2，TP_PHASES=AB）。手段：tb_tp_measure.sv 加 +TP_PROBE 门控对拍探针（[CCALC]/[CEXP]/[CTAG] 逐比对记录 calc/exp/sid/包序/FIFO 指针，纯观测零行为改动、RTL 零改动），服务器 make flists run_analysis run_elaboration 全链重编后短测。日志：sim/logs/20261210_e4_bisect/{e4_bisect.log, def3_probe.log}。

**二分裁决：「exp/calc 值全不同」支＝值链错误；非比对通路（无同值误判）、非配对错位（错位模式=无）。**

证据（CTAG 表样例，pkt=比对包序=calc 完成序，rdp=FIFO 弹出指针）：

| pkt | cyc | sid | calc | exp | MATCH | rdp |
|---|---|---|---|---|---|---|
| 1 | 16695 | 0 | 1b67bfab…9ff9 | 2ab6055d…4819 | 0 | 0 |
| 2 | 20803 | 3 | a6706aa6…83e9 | 71704428…f60f | 0 | 1 |
| 3 | 26957 | 2 | eda451d6…94ce | **714d810b…a4d4** | 0 | 2 |
| 4 | 33112 | 1 | 12dadfc8…a892 | 2b680e9e…07be | 0 | 3 |
| 7 | 43375 | 2 | fc9bb30c…d992 | **714d810b…a4d4** | 0 | 5 |

- 8 包 calc 值集合 ∩ exp 值集合 = **空集**（A/B 两轮 16 比对全 MATCH=0），不存在 exp[i]=calc[j] 任何配对 ⇒ 配对错位置换假说（P1 FIFO「按包序配对」在多流交错失效）**排除**：弹出序与 calc 完成序严格 1:1（rdp 0→7 递增、cnt 正常），P1 FIFO 假设在交错流下成立。
- **exp 侧错值实锤**：sid=2 两包 exp 同值 714d810b…（e=3/e=7），而 capA 回放喂 DEC 得两包 calc 不同（eda4≠fc9b）⇒ 两包密文必不同 ⇒ 真实 ENC tag 必不同 ⇒ exp 值必错（TB 捕获为逐 tag_enc_valid 采样、无重复逻辑；128b 碰撞概率 ~2^-125）。重复呈 stride-4 周期＝按 sid 粘滞特征。
- calc 侧 8 包 A/B 两轮完全复现同值（确定性、非随机），但无 golden 对照**不自证正确**；主嫌疑＝exp 值链（ENC tag 生成 / E_K(J0) 按 sid 粘滞 / M7 exp 供给）系统性错值，calc 链待 golden 复算对拍后才可结案（不排除双错）。

次疑点 TB 回环 exp 供给序：**排除**（到达序=包序、无错位）；但 exp **值**错误保留——错误在 exp 值的生成/传输链而非顺序。指向：① ENC 侧 u_ghash_enc tag/E_K(J0) 生成链（sid 粘滞）② M7 exp 通路取值。建议下一步：ENC 侧 o_tag_calc 提交拍对拍 Python GHASH golden（复用 tools/m5_gf_check.py），或 unit 级 tb_unit_ghash_tag 向量 vs 本系统 ENC 同输入对拍。


## 13. R1 修复：gcm_ctl res-tag 读出竞态（2026-12-10，小豪，D-2026-12-10-17 R1）

### 13.1 实锤（三分定位）
pkt7 tag 读出拍（gcm_ctl.sv :640 o_res_tag=w_tag_reg[w_bf_sid[w_bf_rp]]，经 gcm_axis_if :857/:879 desc 锁存）**早于**写入拍（:432 w_tag_reg[i_gh_tag_sid]<=i_gh_tag_calc）5 拍 → desc 锁到 pkt3 per-sid 残留（stride-4 粘滞，与 §12 exp 同值签名 e=3/e=7 714d810b 一致；但 R1 不能解释全部 exp 失配，calc 链冲突归 R2）。其余 7 包写先于读 7~19 拍侥幸通过。

### 13.2 修复（选 A：提交等待，最小 diff 14+/1-，仅 rtl/gcm_ctl/gcm_ctl.sv）
- w_tag_rdy[STREAM_NUM-1:0] 提交令牌（:262 声明）：置= i_gh_tag_valid 提交（:437，与 w_tag_reg 同拍）、清= 任何包尾弹出（:434-435 o_res_valid&&i_res_tready&&o_res_tlast，sid 取 o_res_sid 免声明序前移）；**置位语句后写=同拍置>清**（防 byp/drop 同拍弹出吞新令牌）；复位/软复位清零（:355/:370）。
- 闸门（:643-647）：w_tag_wait = w_bf_last && !w_bf_byp && !w_bf_drop && !w_tag_rdy[sid]；o_res_valid = w_head_ok && !w_tag_wait。非 byp/drop 包尾（Tag 字段拍）须待本包提交令牌后放行；byp/drop 包不出 Tag（旁路 '0/concl=0）不置令牌不设闸，恒零等待。
- 单 always_ff 驱动 w_tag_rdy（D-10-14 ICPD 教训）；w_tag_vld/o_tag_valid/BF 计数/ks epoch-keep 域零改动（DEF-2/4/6 零回退）。

### 13.3 自证推演（pkt7 逐拍表，W=写入拍=0 基准）
| 拍 | 事件 | w_tag_rdy[sid7] | o_res_valid(p7 TLAST) | desc tag 锁存 |
|---|---|---|---|---|
| -5（修前读出拍） | BF 队头=p7 TLAST、w_head_ok=1 | 0 | 修前 1→锁 pkt3 残留；**修后 0（w_tag_wait=1）** | 修后不锁存 |
| -4..-1 | p7 TLAST 被闸（下游就绪亦无效） | 0 | 0 | — |
| 0（W） | :432 写入 w_tag_reg[sid7]=tag7、令牌置位（拍末生效） | 0→1 | 0 | — |
| +1 | 令牌=1 且 w_tag_reg=tag7 可见 | 1 | 1 | **tag7 ✓（读出拍 +1 ≥ 写入拍 0）** |
| +2 | 弹出，:435 令牌清零 | 0 | — | — |

常规 7 包：写先于读 7~19 拍 ⇒ 读出拍令牌已置、闸门透明，**常规路径零附加延迟**（仅包尾拍多一个组合 AND）。边界保证：p7 全部 GHASH 块在其收拍已入 M5 保持寄存器→ghash_core，提交事件必然到达（ghash 调度不依赖 res 弹出），等待上界=GHASH 尾窗+ST_GH_FINAL 提交延迟（实测 ~5 拍量级）；无死锁（byp/drop/REJ 不置令牌亦不设闸）。

### 13.4 双门与 elaboration
- vlogan（remote_vlogan_check_m6.py，独立目录 sim/vlogan_m6）：EXIT=0、Error=0（首次 IND 声明序报错已修——w_bf_rp/w_bf_sid 声明晚于 block A，改用端口 o_res_sid 同值等价）。
- verilator lint（remote_lint_check_m6.py）：EXIT=0，UNDRIVEN/UNUSED/WARN 全 0。
- **elaboration（make run_analysis run_elaboration）挂起**：服务器 simv_tb_tp_measure（urt2_FIXED_pps300，小刘 R2 探针回归）在跑 1h01m+、urt2.flag 未出现，按派单不 make 重链 simv；flag 出现后补跑全链并回贴日志（已挂定时检查）。

### 13.5 残余风险（2 项，均不劣于修前）
1. **同 sid 双提交超前覆写**：同 sid 两包提交均先于前包弹出到达时，弹出取最新值错位。触达需 ≥4 包（stride-4 同 sid 间距）同时滞留 BF，受 BF=64 深 + 现行 ≥130 拍/包经 BF 满闸结构性排除；≤15 拍/包微包 + 长反压可触。加固建议（后续 P 级）：per-sid Tag 2 深提交队列或 BF 项内嵌 tag。
2. **E2-drop 包令牌泄漏**：E2 包（长度错，包尾 drop=1）GHASH 已提交但包尾弹出不消费令牌，残留令牌可使下一同 sid 包尾提前放行读到 E2 包 tag（错误注入场景）；其间任何包尾弹出自然清污。修前该场景本就读残留，行为不劣化。
