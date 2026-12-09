# DEF-2026-12-08-4（P1）M6 gcm_ctl 零气泡拍流 res 写出侧断流（keystream 推进域）

- 提交人：小刘（交叉验证发现）｜修复人：小刘｜复审：小豪（转复审角色）
- 日期：2026-12-08｜状态：OPEN→FIXED→**CLOSED（关账复审 CONFIRMED_FIXED，见 §9，裁决人：小豪 2026-12-08）**

## 1. 实测断点形态（OBSERVED 为准，TC-M6-11/12/13 基线 sim/logs/20261208_m6_bubbleless/）

| 用例 | OBSERVED（未修） | EXPECT | 断点 |
|---|---|---|---|
| TC-11 零气泡 2 拍包×2 | acc=4 gh=4 gh_tlast=2 res=1 res_tlast=0 fsm=001 | res=4 res_tlast=2 | res 侧 |
| TC-12 REJ 3 拍+探针 2 拍 | acc=5 gh=2 gh_tlast=1 res=1 res_tlast=0 | res=2 res_tlast=1 | res 侧 |
| TC-13 混合正常/REJ/旁路 | acc=6 gh=2 gh_tlast=1 res=1 res_tlast=0 | res=4 res_tlast=2 | res 侧 |

三用例 **GHASH 侧全部符合预期**（acc/gh/gh_tlast 正常、FSM 回 IDLE、无孤儿拍入 GHASH）；
断点集中在 **res 写出侧**：BF 仅出 SOP 首拍（纯 AAD、mask=0、need=0）即停，其后队头永卡。

## 2. 根因（推翻交叉验证预判，以实测重构）

预判「SOP 译码拍吞第 2 拍 → GHASH 孤儿/TLAST 被吞」**未出现**（GHASH/FSM 全对）。真根因在
**keystream 推进域**：`o_ctr_blk_adv/o_enc_blk_valid` 仅在 `ST_CTL_PAYLOAD` 态发射（原 :521/:527）。
alen=64 的 2 拍包 SOP 拍吃光 AAD（w_aad_left=0）后 FSM 进 AAD 态，载荷拍在 **AAD 态**被收
→ 0 推进 → 0 keystream → `w_head_ok`（need=64 > ks_cnt=0）恒假 → BF 队头永卡（FIFO 队头
阻塞）→ res=1/res_tlast=0。TC-13 旁路拍 mask=0 本可直出，但被队头阻塞同因断流。

## 3. 修复（res 写出侧零气泡，keystream 推进口径）

```diff
+    // w_beat_pay：含载荷字节的收拍（区间 [base,base+64)∩[alen,plen)≠∅ 且非 byp/drop/rej）
+    wire [PKT_LEN_W-1:0] w_eff_base = (i_blk_sop && (w_state == ST_CTL_IDLE)) ? 0 : w_pkt_pos;
+    wire [PKT_LEN_W-1:0] w_eff_plen = i_blk_sop ? w_tu_plen : w_cur_plen;
+    wire [AAD_LEN_W-1:0] w_eff_alen = i_blk_sop ? w_tu_alen : w_cur_alen;
+    wire w_beat_pay = !(w_eff_byp || w_eff_drop || w_eff_rej)
+                      && (w_eff_base < w_eff_plen)
+                      && ((w_eff_base + 64) > w_eff_alen);
-    assign o_ctr_blk_adv  = w_acc && (w_state == ST_CTL_PAYLOAD) && !w_cur_byp;
+    assign o_ctr_blk_adv  = w_acc && w_beat_pay;
-    assign o_enc_blk_valid= (w_state == ST_CTL_PAYLOAD) ? i_ctr_valid : 4'b0;
+    assign o_enc_blk_valid= w_beat_pay ? i_ctr_valid : 4'b0;
```
（另有 round-1 的 :601 门控 `(w_state != ST_CTL_SOP)` 保留：SOP 译码拍不收拍，防零气泡
第 2 拍在译码拍被收的 TLAST 吞/竞态——本轮实测未触发，属纵深防御，与本修复叠加。）

## 4. 零气泡语义推演（修复后）

| 场景 | 推演 |
|---|---|
| TC-11 alen=64 2 拍包×2 | beat1 载荷拍落 AAD 态→w_beat_pay=1→adv=64B keystream→need=64≤ks_cnt→出流；每包 res=2/TLAST=1，合计 4/2 ✅ |
| TC-12 REJ 3 拍+探针 | REJ 拍 w_eff_rej=1→不推进不写 BF（吞噬保持）；探针同 TC-11 → res=2/1 ✅ |
| TC-13 混合流 | 正常包 2 拍出流；REJ 0 泄漏；旁路拍 need=0 直出（队头不再阻塞）→ res=4/2 ✅ |
| 混合段拍（alen%64≠0） | 混合拍 w_beat_pay=1 也推进 → 每载荷拍推进 64B ≥ 该拍 need≤64B，供需前缀恒等式成立，无 keystream 欠推 ✅ |
| TC-6-9 回归 | 包1 载荷 1 拍+包2 载荷 2 拍=3 → adv_cnt==3 断言不变 ✅ |

## 5. 双门复验（sim/vlogan_m6/，2026-12-08）

- vlogan：`remote_vlogan_check_m6.py` → EXIT=0 Error=0（vlogan_m6.log）
- lint：`remote_lint_check_m6.py` → EXIT=0 UNDRIVEN/UNUSED/%Warning 全 0（lint_gcm_ctl.log）

## 6. 既有 8 处修复零回退（git diff 核对）

DEF-1 五处（:261-263/:601 DEF-A 项原文保留/:731/DEF-A/DEF-C）+ DEF-2 三处（:367-369/
:726-728/:723）均在 diff 外，零触碰；TC-M6-9 adv_cnt==3 语义不变（§4 末行）。

## 7. DEF-2026-12-08-3 前提复核（任务附带）

- **症状前提反证成立**：TC-M6-10（alen=96 混合段）OBSERVED res=3/3 完成——「alen<128 res 停等」
  预测**误报**（w_head_ok 为累计判据 `need≤ks_cnt`，纯载荷拍的推进可覆盖混合拍的 need）。
- **但根因真实且更隐蔽**：旧口径混合段拍 0 推进 → keystream 欠推（TC-10 需求 96B 实推 64B），
  读越界旧字节 → **载荷 XOR 数据静默错误**；TB 不比对 payload XOR（仅 AAD/旁路直通比对）故不可见。
- **处置建议**：DEF-3 关闭（症状误报）；其根因（推进节奏解耦）已由本单 w_beat_pay 口径**一并收口**
  （每载荷拍推进 64B ≥ 该拍 need≤64B，供需前缀恒等式成立，欠推消除）；残余移交项：**建议小孙
  在 TB 补 payload XOR 数据比对**（防静默数据错回归，属 TB 侧，本单不动 TB）。

## 8. 遗留/移交

- 零气泡拍内用例：小孙复验（BUBBLELESS_RESULT 转 PASS 依据：TC-11~13 全 PASS 且 TC-1~10 保持 PASS）；
- DEF-3 按 §7 建议关闭（症状误报+根因并入本单）；
- TB payload XOR 数据比对缺口移交小孙。

## 9. 关账复审（裁决人：小豪，2026-12-08，只裁决不改码）

**裁决：CONFIRMED_FIXED → CLOSED**（附 M4 节奏确认结论与移交项）

1. 零气泡复验实证（reverify2 归档 `console_reg_tb_unit_gcm_ctl.log`）：TC-M6-11/12/13
   OBS→EXPECT 全转 PASS（res=4/tlast=2、res=2/1、res=4/2，fsm=001 回收、REJ 零泄漏、
   旁路原文直通）；XOR 累计失配计数自 TC-10 后冻结 106（TC-9=71+TC-10=35），
   cmp_bytes 704→1344 = **零气泡域 640B 零新增失配**、resid_ks=0——framing+数据双确认。
2. 修复现场核对（RTL MD5=880C66E3…，无混版）：w_beat_pay（:498-505）/o_ctr_blk_adv（:538）/
   o_enc_blk_valid（:544）与 §3 diff 一致；8 处既有修复（DEF-1 五处+DEF-2 三处）零回退
   （git diff 确认工作区仅叠加 D-7 lint 改动）。
3. **M4 gcm_ctr 节奏确认（附加复审项）：部分一致 / 需调整（1 项移交）**
   - 一致域（本单目标域）：AAD 态载荷拍（混合段/第 2 拍起）最早出现在 T+2（SOP@T 接纳→
     T+1 ST_CTL_SOP 译码态禁收拍→T+2 起收拍），M4 pkt_start@T→J0@T+1→ST_CTR_RUN@T+2，
     adv 仅 RUN 采样〔gcm_ctr.sv :18 契约〕——**SOP 译码 1 拍气泡恰好吸收 J0 登记延迟**，
     adv=载荷拍数 与 M4 4 块/拍推进对齐（TC-11~13 resid_ks=0 实证）。
   - **需调整域（新发现，移交 DEF-5 或新立单）**：SOP 接纳拍含载荷（1≤alen<64 正常包、
     单拍包 alen<plen）时 w_beat_pay=1，adv 与 o_pkt_start（:533）**同拍**发射；M4 此拍在
     ST_CTR_IDLE，契约明示 adv 仅 RUN 有效→adv/last 静默丢弃：keystream 欠推 64B→XOR
     静默错/停等；单拍包场景 o_ctr_blk_last（:539）同丢→M4 滞留 RUN→下一包 pkt_start
     不采样→IV 递增/keystream 级联错位。该分支现 TB 未覆盖（TC-9/10/11~13 的 SOP 拍均
     纯 AAD）。修复方向：gcm_ctl adv 发射排除 SOP 接纳拍并挂起至 M4 RUN（或 M4/M6 契约
     变更走 ICD 评审）；属 keystream 推进/收口域，与 DEF-5（w_ks_* 收口）同族同文件，
     建议并入 DEF-5 收口范围一并修复+回归。
4. DEF-3 处置确认（任务附带）：症状误报关单维持（TC-10 res=3/3 反证）；根因真实（TC-10
   mismatch=35 欠推实证）归并 DEF-5——**同意**，其中「根因已由本单一并收口」的 §7 原结论
   被 XOR 实测部分证伪（欠推残余仍在 keystream 收口域），以 DEF-5 关账为准。
