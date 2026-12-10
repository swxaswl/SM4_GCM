# 缺陷单 DEF-2026-12-09-3：byp 域直出数据错位（恒差 0xAF 字节错位特征）

- 发现：TC-TP 复测旁路 smoke（+TP_BYPASS，2026-12-09，sim/logs/20261209_tp_measure/tp_smoke_bypass.log）
- 状态：**CLOSED-PENDING-RETEST**（RTL 修复+交叉验证全 CONFIRMED〔D-2026-12-10-2〕；关闭判据=byp XOR=0+dec_done=8 统一复测实证）
- 严重度：中（仅 byp 域；GCM 核心域 XOR=0 数据全对，不影响主数据通路）
- 候选责任人：小刘/小豪（M7 数据拼装域）

## 1. 现象

byp 域 XOR 回环比对首个包即 FAIL，**恒差特征=字节错位**（同一路数据流整体偏移）：

```
[XOR-FAIL] 32168000 sid=0 sp=0 pos=0 exp=00 got=af
[XOR-FAIL] 32168000 sid=0 sp=0 pos=1 exp=1d got=cc
[XOR-FAIL] 32168000 sid=0 sp=0 pos=2 exp=3a got=e9
[XOR-FAIL] 32168000 sid=0 sp=0 pos=3 exp=57 got=06
...
```

- exp 序列 00,1D,3A,57,74,91,AE,CB 步进 0x1D；got=exp+0xAF 恒差（byte 级）——典型**字节偏移/拼装错位**（got[pos]=exp[pos-1] 类错位或字节通道串位）；
- 同时刻 in_beats/out_beats 正常推进（1635/604→8192/8192 全流交付）——**数据流本身通、内容错位**；
- GCM 模式同 TB 同激励 XOR=0（tp_measure_FIXED/RANDOM log XOR-FAIL 计数=0）——错位**仅限 byp 直出路径**。

## 2. 首次暴露时点（重要）

DEF-2026-12-09-2 次生①修复（gcm_axis_if pass_ok `concl && !byp` → `concl || byp`）**放行 byp 包后首次暴露**——此前 byp 包被误丢弃（out_beats=0），错位不可见。即：修复①打通了 byp 输出，本缺陷是打通后露出的**下游数据拼装问题**。

## 3. 候选根因域（待定位）

M7 gcm_axis_if byp 直出数据链：
1. byp 数据拼装/字节对齐（w_in_*_byp 标记与数据 beat 对齐、64B beat 字节通道序）；
2. 存转缓冲写入侧 byp 包与 core 包的字节偏移混用（写指针/残留字节处理）；
3. 读出侧输出拼装对 byp 包的首拍偏移（与 core 包 TLAST 对齐逻辑差异）。

## 4. 影响与处置

- 影响：byp（纯旁路/原文直出）模式交付数据不可信；GCM 加解密主功能不受影响（XOR=0 实证）；
- 处置：定位修复后 tb_tp_measure byp smoke 复测（XOR=0 为关闭判据）+ 交叉验证；
- 注意：与 DEF-2026-12-09-2 次生②（o_bypass=w_eff_byp）无已知交互，但定位时一并确认首包标记正确。

## 6. 静态定位（小刘，2026-12-09，只读）

1. **0xAF 机理解码**：got[k]=plain(8064+k)=29k+175 恒差——**排除键流 XOR 混入**（XOR 差应非常数）、**排除字节通道串位**（M7 全链 512b 整字搬运零重拼装）；错位性质=**帧界/拍对齐错位**（数据本体完好），比对窗口偏离真实流约 **126 拍（8064B）**（另有 pkt1@169 族解，8 字节日志多解歧义需波形收敛）。
2. **行级结构缺陷实锤（byp 零气泡独有）**：写 FSM `ST_OUT_CHECK` 单拍空洞——gcm_axis_if.sv:876-879（ENC）/1244-1246（DEC）：CHECK 拍接收的 beat 只写 RAM 而 `w_buf_*_start` 仅 ST_OUT_IDLE 锁存（:842/:1212）→ byp 背靠背包界次包首拍落 CHECK 拍 → desc start 差 1 字、整包错位 1 拍且包尾吞次包首拍；GCM 路径有天然气泡不触发。量级 ±1 拍，不能单独解释 126 拍偏移。
3. **口径更正（重要）**：本单 §1 "in/out 8192 全流交付"**仅指 ENC 侧**；**DEC 侧仅出 2 包即死锁**（dec_done=2 恒定、无 dec_driver done、phase A fork..join 挂死，tp_smoke_bypass.log:82-144）——与帧界错位同源待波形。
4. **修复方案（未执行）**：① CHECK 拍并入 IDLE 首拍锁存语义（start 锁存条件改 `w_wr_*_accept && (IDLE||CHECK)`）——注意与 DEF-2026-12-09-2 ②返工（:279-281/:389-391）交互需交叉评审；② 126 拍偏移与 DEC 死锁待波形定位（打点 w_out_*_wr_state/w_buf_*_start/desc/w_out_*_byp_eff 于前 2 包界）。
5. **关闭判据**：byp 域 XOR=0 + dec_done=8 + 全相位跑完。

## 8. 波形收敛结论（小孙，2026-12-09，TB 侧层级打点，RTL 零改动）

证据：sim/logs/20261209_def3_wave/def3_probe.log（+TP_PROBE 打点：dut.u_axis_if.* 写侧包界/desc 对账/DEC FSM 快照）+ def3_smoke_byp.log；重编重跑脚本 remote_def3_wave.py（vlogan+simv 复用 lib_rtl）。

1. **126 拍偏移唯一解 = pkt1 族（pkt0@126 族排除）**：ENC/DEC pkt0 desc 对账全对（PWR/PDESC-ENC pkt0 real_start=0/real_words=1024 = desc_start=0/words=1024；PWR/PDESC-DEC pkt0 同；POUT-DEC pkt0 data0 与 ENC pkt0 真实首拍逐字节一致，sid0-sp0 全 64KB XOR 零失配）→ pkt0 帧界不错位。**错位唯一进入点=第 2 包界（pkt1）**：cyc=6425（恰为 POUT-DEC pkt0 SOP 读侧起吐同拍）起 DEC 写侧被碎成 1 拍/包（PWR-DEC pkt1 SOP+TLAST 同拍 real_words=1，pkt2/pkt3 同），desc 退化为 words=1/start=截断小址（PDESC-DEC desc_words=1、desc_start=0/2），pkt1 真实 1024 拍流打散，输出帧界（tuser/tlast）与数据流错位 → XOR 恒差特征；POUT-DEC pkt1' 与 pkt2' 输出 64B 逐字节全同（同拍重复入账）实锤碎包重复。126/169 两族为同一碎包机制的不同时序解（碎包起点随气泡漂移）。
2. **DEC 死锁机制**：PDEC 快照（cyc≥20000 起 20 条全同）：写 FSM 停 `ST_OUT_FILL`、owner=2（byp 占写口）、desc_cnt=0、byp_gnt=0、res_vld=0、inflight=0、s_rdy=0、skid_pop=0、读 FSM 停 IDLE。由 gcm_axis_if.sv:1109-1114 排除法（owner=2✓、desc_cnt=0≠DESC_DEPTH✓、res_vld=0✓）→ 唯一剩余阻塞条件=**:1112 `w_buf_dec_used==BUF_WORDS`**：碎包+CHECK 空洞吞拍（:1244-1246 无登记）+IDLE 单拍路径 words_r 恒 1（:1216）使 rd_ext 永远追不上 wr_ext，缓冲区残字节累积填满 → byp_grant 恒 0 → 输入 FIFO 饱和 → o_s_axis_dec_tready=0 → dec_driver 挂死 → fork..join 挂死（dec_done 恒定，本次=3，原 log=2）。
3. **残余未收敛**：逐拍 tlast=1 的最终来源（i_res_dec 流 tlast vs FIFO LAST 位，:1120）未逐拍打点区分；与小豪 gcm_ctl 在改位（本次 RTL 快照与原 log 已有差异：dec_done 2→3）需修复后统一复测。关闭判据不变：byp XOR=0 + dec_done=8 + 全相位跑完。

## 7. 记录

- 2026-12-09 经理立单（交接检查点 §2-2 落地）；2026-12-09 小刘静态定位（§6）；波形收敛待派。

## 9. 修复记录（小豪，2026-12-10，D-22 派单，仅改 gcm_axis_if.sv）

### 9.1 修复点（最小 diff，ENC/DEC 同构各一套）

| # | 位置 | 修复 |
|---|---|---|
| ①② | 写 FSM `ST_OUT_IDLE, ST_OUT_CHECK` 合并受理（ENC 原 :840/:876、DEC 原 :1210/:1244） | CHECK 拍与 IDLE 同权受理新包首拍：`w_buf_*_start` 随 `w_wr_*_accept && (IDLE||CHECK)` 锁存；CHECK 拍 accept&&last 直接登记 1 拍包（不吞拍）；accept 非 last 进 FILL；CHECK 无受理拍回 IDLE（防 desc 重复 push）。**byte_cnt/words_cnt 不再泄漏进下一包登记（"TLAST 误并入"即此空洞：重复 TLAST 拍落 CHECK 拍被吞、其字节并入次包 cnt_r——波形 POUT-DEC pkt2' tuser cnt=128=64(吞拍)+64 实证）** |
| ③ | `w_desc_*_words_r <= (BUF_AW+1)'(1)` → `w_wr_*_words_cnt + 1'b1`（ENC 原 :846、DEC 原 :1216） | IDLE 单拍路径 words_r 不再恒 1，含 CHECK 拍累计；ENC 同构行同修 |
| ②附 | 写侧仲裁 desc 满判据 `w_desc_*_room`（:722 附近 ENC / :1110 附近 DEC） | CHECK 拍可登记 1 拍包 → 在途 push 计入满判据（`(cnt + (state==CHECK)) < DESC_DEPTH`），防 CHECK 拍连续 1 拍包时 desc FIFO 溢出（原 `cnt != DEPTH` 只防存量） |

不触碰：pop 侧 byp 判定（②返工 :279-281/:389-391 及 DEC 同构）零改动；DEF 系 30+ 处及①②③ CONFIRMED 修复全部保留。

### 9.2 逐拍推演自证（byp 背靠背，修复后 desc 帧界对账）

场景 A 零气泡（次包首拍恰落 CHECK 拍，最恶劣对齐；pkt k = 1024 拍×64B，start 记扩展址）：

| 拍 | FSM(拍前) | accept | 动作 | desc 对账 |
|---|---|---|---|---|
| T | IDLE | pkt0 b0 | start=S0 | — |
| T+1..T+1022 | FILL | b1..b1022 | 累计 | — |
| T+1023 | FILL | b1023(last) | →CHECK+登记 | start=S0 words=1024 cnt=65536 ✓ |
| T+1024 | CHECK | pkt1 b0 | start=S0+1024→FILL（旧码：吞拍） | push pkt0 ✓ |
| … | FILL | … | | |
| T+2047 | FILL | pkt1 b1023 | →CHECK+登记 | start=S0+1024 words=1024 cnt=65536 ✓（旧码 start=S0+1025/吞 b0） |

8 包背靠背逐包：desc start=S0+k·1024、words=1024、cnt=65536，与真实写 span 逐字对账 ✓；1 拍包背靠背（IDLE/CHECK 交替）逐包 words=1 ✓。

场景 B 波形实测流（3 重复 TLAST 拍 + pkt1 真实 1024 拍）：修复后 dup1/dup2/dup3 各登记 1 拍包（cnt=64 各自独立，旧码 dup2 被吞、cnt 泄入 dup3=128）；pkt1 b0 落 CHECK 拍正常入账 → desc start=addr(b0) words=1024 cnt=65536（旧码 start 差 1 字/包尾吞次包首拍）。Σdesc words = Σ写拍数 → rd_ext 收敛 wr_ext，残字不累积，:1112 used==BUF_WORDS 死锁条件不复现 ✓。

②返工交互：pop 侧 byp 判定（SOP 拍采样 i_byp_*）与写 FSM 正交；写侧 owner/inflight 门控逐拍核对（1 拍包 accept&&last → owner≤0、inflight 恒 0）无冲突 ✓。

### 9.3 确认项④裁决（逐拍 tlast=1 来源）

- **= FIFO LAST 位（:1120 mux byp 支路 `w_fifo_dec_out[BEAT_LAST_LSB]`），非 i_res_dec 流**。证据：碎包拍 desc byp=1（= `w_byp_dec_grant=1`，与 `w_res_dec_grant` 互斥，:1106-1114 穷举：owner=0 时 res_vld 必为 0）+ PDEC 快照 res_vld=0。
- 上溯：FIFO LAST 位=skid 打包原样（:533-537）= i_s_axis_dec_tlast → **输入侧存在重复 TLAST 拍**。实证：POUT-DEC pkt1' 与 pkt2' 读 RAM[0]/RAM[2]（相邻 2 accept 写入）64B 逐字节全同，而 `plain_byte` 模式任意两相邻拍（含跨 sid/sp 组合）不可能同数据 → 非两个合法拍，是同一拍重复入账。
- 触发源（TB 侧，本单不修，移交小孙/小宇）：`tb_tp_measure.sv` dec_driver(src=1 影子回环) :256-258 —— sh_q 空窗分支 `continue` 时 tvalid 保持、上一已接收拍被重复握手（AXIS 语义即多拍）；byp 域 1:1 节奏下 ENC 输出包间气泡每处产生 ~3 个重复 TLAST 拍（与 PWR-DEC 6425/6426/6427 三碎包数目吻合）；enc_driver/dec_driver(src=2) 队列预填无此问题（ENC 同 run 干净 ✓）。GCM 域因核路径节奏慢于影子填充不触发（XOR=0 兼容）。
- 碎包机制总判：**TB 重复 TLAST 拍（触发源）× CHECK 空洞吞拍/计数泄漏（RTL 放大器）** = 波形的 1 拍/包碎包 + desc start 差 1 字 + 死锁；RTL 侧本单已修，XOR=0 关闭判据尚需 TB 重复拍修复后复测确认。

### 9.4 双门与遗留

- 双门（vlogan M7 + verilator lint，10.10.30.100，脚本 scripts/remote_def3_fix_gate.py，产物 sim/vlogan_m7_def3/）：
  ① vlogan：VLOGAN_EXIT=0、error=0、Warning=1（仅 LNX_OS_VERUN 环境类，判据过滤）；
  ② verilator --lint-only -sv -Wall：VERILATOR_EXIT=0、UNDRIVEN=0、UNUSED=0、无其他 %Warning（首跑有 4 条 WIDTH（COND 1b→5b），已用 `$bits(...)'()` 尺寸转换清零后复跑）。
- 遗留风险：① TB dec_driver 影子回环重复拍（TB 侧缺陷，移交）——在其修复前 byp XOR-FAIL 预计仍残留（重复拍作为合法 1 拍包进入输出流），本单 RTL 修复消除碎包登记/吞拍/死锁；② desc 满判据在途 push 已防护，但 CHECK 连续 1 拍包 + desc 深度边界场景建议复测覆盖；③ 未跑仿真（按派单，小刘 DEF-6 定位完统一复测防编译冲突）。

## TB 侧源头修复（2026-12-10，小孙，D-2026-12-10-1）

- **修复**：tb_tp_measure.sv dec_driver(src=1) 影子回环空窗分支（原 :258）撤 TVALID/插气泡——`else begin s_dec_tvalid <= 1'b0; s_dec_tlast <= 1'b0; @(posedge clk_data); continue; end`；空窗不再重复握手上一拍（遗留风险①的重复 TLAST 源头消除）。判据/期望值/XOR 逻辑零改动，激励改动仅此 1 。
- **byp 复测快照（TB 修复 + DEF-3 修复合并效应，sim/logs/20261210_tb_fix_probe/tp_byp_smoke.log）**：XOR mismatch=**458752**（cmp=524288，**未归零**）、dec_done=**7**/8（未到 8）；in/out 8192 全流、byte_err=0、ERR-PULSE=0、驱动全收口（dec_done 2→7，旧版 dec_driver 挂死已解）。
- **残余定性**：458752=7×65536 为**整包失配**，首失配 (sid=0 sp=1 pos=0)、仅首包 64KB 匹配——与旧版"恒差 0xAF 逐拍失配"签名不同，**非重复拍**（重复拍已消除）；指向 byp 输出**包标签/包序错位**（TUSER.SID/序 语义）——即本单定位残余"126 偏移/拼装"家族。
- **结论**：本单 **XOR=0 关闭判据未达成**，byp 余仍在；重复拍触发源已消除，剩 RTL 装侧待续查。
