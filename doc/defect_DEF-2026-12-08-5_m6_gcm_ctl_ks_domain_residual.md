# DEF-2026-12-08-5 修复记录（keystream 收口/推进域残余，2026-12-08，小刘）
范围：D-2026-12-08-12 裁决并入三症状，全部在 rtl/gcm_ctl/gcm_ctl.sv（M4/M3/TB 零改动）。

## 1. 根因复核（对照 reverify_xor_report.md 失配表，修正此前"DEF-4 已收口"误判）
- ①TC-9 b4 用 b3 的 KS：`o_enc_blk_valid = w_beat_pay ? i_ctr_valid`（原:544）为**电平**非
  w_acc 脉冲——载荷拍停顿/气泡拍重复发射同一 CTR 组（M3 接收拍=adv&&valid〔sm4_enc_core:501〕
  判为新数据拍）→ KS 流多 64B → b4 消费 b3 组，与"b4 用 b3 的 KS"逐字节反推吻合。并发险象：
  :787-791 同拍 push 归零固定 wp=64（假定写址 0..63，实际写在旧 wp）；w_ks_cnt 只加不减
  （w_head_ok 恒松，弹出可超前读旧值）。
- ②TC-10 k=32..63 KS 缺失：混合拍（alen%64≠0，如 96）adv 在 accept 拍发射，落 M4 J0 态
  （pkt_start@T→J0@T+1→RUN@T+2，gcm_ctr.sv:18）被丢 → 该拍 4 块 KS 组不生成 → 尾拍 k=32..63
  读未写域 = 缺失×32+值不符×3（64B 组只到前 32B）。DEF-4 仅修"推进判据"（w_beat_pay），
  未修"发射时序"，故残余。
- ③ADV-SOP 同拍违例：SOP 含载荷（1≤alen<64/单拍包）adv/last 与 pkt_start 同拍落 M4 IDLE
  被丢 → 单拍包 M4 无 last 永滞 RUN、级联失步（现 TB 未覆盖，按裁决并入）。

## 2. 修复（6 处最小 diff，仅 gcm_ctl.sv）
1. :506-515 新增 w_adv_q1/q2、w_adv_last_q1/q2、w_adv_in=w_acc&&w_beat_pay、w_adv_out；
2. :548 o_ctr_blk_adv = w_adv_out（DEF-4 的 w_beat_pay 判据**保留**，仅发射推迟 2 拍）；
3. :550 o_ctr_blk_last = adv_out && w_adv_last_q2（last 随 adv 同拍推迟）；
4. :555 o_enc_blk_valid = w_adv_out ? i_ctr_valid : 0（电平→同拍脉冲，消重复发射）；
5. :718-745 复位/软复位双清 + 每拍 2 级移位；
6. :792-815 KS 收口/推进域：cnt 消费入账（净入账=同拍 push-need）；tlast 收口同拍 push 时
   rp/wp/cnt 基址跟随本拍写入址（rp<=w_ks_wp、wp<=w_ks_wp+64、cnt<=64），非同拍维持全零。

## 3. 修复推演（失配表对照）
- TC-9 b4 对齐：停顿拍零发射 → KS 流恰 5 组×64B 无重复 → b4 读 256..319=自组 g4 ✓；
  同拍归零域后新包 b0 读址对准写址；cnt 入账后弹出不超前在写域。
- TC-10 k=32..63 覆盖：混合拍 adv 推迟至 RUN 态被收（T+2）→ g0（{2..5}）照发；尾拍 last
  同推迟被收 → 尾截断 mask=0011 发 32B → 流 96B=载荷 96B，k=32..63（流 64..95=E(6),E(7)）✓。
- ③单拍包（1≤alen<64）：adv_in@T、adv_out@T+2（RUN）、last 同到 → M4 收后回 IDLE 无滞留；
  alen<64 多拍：T/T+1 两拍 adv 分别 T+2/T+3 落 RUN ✓；pkt_start@T+2 无撞车（收口最迟 b+2，
  下包 SOP ≥b+4）。

## 4. 双门 + 12 处零回退（证据）
- vlogan（VCS O-2018.09-SP2）：Error=0，gcm_ctl.sv parse 过（scripts/remote_vlogan_check_m6.py，
  sim/vlogan_m6/vlogan_m6.log）；verilator lint：EXIT=0 UNDRIVEN=0 UNUSED=0 WARN=0
  （scripts/remote_lint_check_m6.py，sim/vlogan_m6/lint_gcm_ctl.log）。
- 12 处既有修复逐条抽查 TOTAL_MISS=0（脚本 12 点位文本核对）：DEF-1 5 处（SOP 分支终端/
  SOP 仅 IDLE 接纳/DROP 直达 DONE/drop 不进 GHASH/BF 生效值）+ DEF-2 5 处（AAD 条件/递减/
  SOP 装载含消耗/SOP 基址 0/REJ 不写 BF）**diff 外零触碰**；DEF-4 2 处判据保留（w_beat_pay
  口径与 o_enc_blk_adv 同步语义不变），:548/:555 为同口径**时序收口**（延伸非回退）。

## 5. 风险/移交
- TB 未覆盖 ③（SOP 含载荷拍），请小孙按裁决补观测点后复验 TC-9/10 XOR 转零 + ③参数域
  （1≤alen<64/单拍包）；本修复不改 TB、不改判据。
- adv 推迟 2 拍使 KS 到达晚 2 节拍，BF/KS 缓冲余量不变（R-M6-6 口径）；上板签核单待
  TC-9/10 XOR 归零后盖章。

## 6. 关账裁决（裁决人：小豪，2026-12-08，REVERIFY3 终验抽核）

**裁决：CONFIRMED_FIXED → CLOSED（DEF-2026-12-08-5 三症状全部关账）**

理由（终验证据与修复点逐条对应，原始日志抽核）：
1. ①重复发射：:555 电平→同拍脉冲（`o_enc_blk_valid = w_adv_out ? i_ctr_valid`）↔ TC-9 XOR 106B→0、
   TC-14/15 ks=adv（2/2、3/3）停顿/气泡拍零重复发射，逐点吻合。
2. ②混合拍 adv 丢：adv 推迟 2 拍落 M4 RUN（:506-515/:548）↔ TC-10 XOR 35B→0 且 res=3/3/TLAST=1
   收齐（原停等 res<3），cmp_bytes 累计 1664 零失配。
3. ③SOP 含载荷拍 adv/last 丢：last 随 adv 同拍推迟（:550/:742-745）↔ TC-14/15 ③域 PASS、
   M4 契约观察器每包回 IDLE 不滞留 RUN（done=2/2、3/3）。
4. RTL 抽核：6 处 diff 锚点全部在位（:512-515/:548/:550/:555/:722-745/:792-815 KS 收口同拍 push
   基址跟随），与修复记录一致。
5. 零回退：TC-M6-1~13 零回退全 PASS（10=OBSERVED 转好）；8 条目回归 8/8 绿（unit 7 + bubbleless
   双 TB 域 TB_RESULT=PASS 一致）；12 处既有修复（DEF-1 5 处/DEF-2 5 处/DEF-4 2 处判据）diff 外
   零触碰，功能回归交叉印证。
6. 归档抽核：reverify3_summary.txt 与 console 原始日志（XOR-CHK/lint/reg）一致，lint 10/10
   EXIT=0 WARN=0 UNDRIVEN=0；VERDICT=REVERIFY3-PASS 成立。

**DEF-3（DEF-2026-12-08-3）过期观察项销注确认**：TC-M6-10 现象转好（res=3/3 收齐 + XOR mismatch=0），
「alen<128 停等」前提不成立，症状误报关单维持、观察项「记录不判」标注确认过期销注（根因已由本单收口）；
TB 内残留注释文本属标签性遗留，不影响判据，由小刘顺手清理。

残留风险（不阻关账）：③域 SOP 含载荷×REJ/E2 并发组合待补用例（记验证计划）；GLS/SDF 上板前确认归 R-M6-6。

## 7. ③域多拍包复核（2026-12-09，小刘，响应 tb_tp_measure 残余断点）

**结论：③修复（adv/last 推迟 2 拍）覆盖足够，SOP 含载荷+多拍载荷域 adv 链静态推演通过；断点在别处
——`o_pkt_payload_blocks` 采样拍差（新缺陷），最小修复 3 处（仅 gcm_ctl.sv）后双门过。**

推演（AAD=16B、plen=1536 多拍包，SOP 拍含 48B 载荷）：
- T0 SOP 接纳：adv_in@T0 → adv_out@T0+2 = M4 首个 RUN 拍（pkt_start@T0→J0@T+1→RUN@T+2）
  精确对齐，M4 可收；后续拍 adv 逐拍落 RUN、adv_last 落 RUN 回 IDLE——**③链无断点**（TC-14/15 PASS 一致）。
- 真断点：`w_pl_blkcnt` 同拍才装载（:387，T0+1 有效），而 gcm_ctr:132 在 i_pkt_start **同拍**采样
  i_payload_blocks → 锁存旧值（首包=0）→ w_blk_rem=0 → `o_ctr_valid`=0 → M3 零接收
  （sm4_enc_core:501 = adv&&valid）→ w_ks_cnt=0 → w_head_ok 恒 0 → BF 不排、满 64 →
  in_beats 冻结 74（=skid2+FIFO8+BF64）、out_beats=0——与 tp_measure 症状逐点吻合。
- 反证 TC-14/15 为何 PASS：tb_unit_gcm_ctl.sv:539 `i_ctr_valid=4'hF` 常数桩，M4 o_ctr_valid
  截断域被掩盖（u_m4_obs 不查 valid）；此前"ADV-SOP 同拍契约违例"判词不成立（推迟 2 拍后已对齐 RUN）。

修复 diff（gcm_ctl.sv，3 处，DEF 系 25+ 处零触碰）：
1. :204 后增 `w_pl_blkcnt_n` 组合直算（表达式自 :387 原样移出）；
2. :387 `w_pl_blkcnt <= w_pl_blkcnt_n;`（同源消重复）；
3. :547 `o_pkt_payload_blocks = (i_blk_sop && IDLE) ? w_pl_blkcnt_n : w_pl_blkcnt;`
   ——pkt_start 同拍输出组合值，M4 采样对齐（E1 超限同拍判定一并修正）。

证据：vlogan（scripts/remote_vlogan_check_m6.py）EXIT=0、Error=0（sim/vlogan_m6/vlogan_m6.log）；
verilator lint（remote_lint_check_m6.py）EXIT=0 UNDRIVEN=0 UNUSED=0 WARN=0。
待复测：tb_tp_measure（GCM 模式 in/out 恢复流、w_head_ok 起摆）由验证侧重跑；旁路模式同症状疑
另有断点（byp 域 need=0 应直通），不在本复核范围，建议另单跟踪。
