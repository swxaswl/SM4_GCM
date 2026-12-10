# E4 定位（DEC 第二丢弃源）——只读定位，零代码改动，小豪 2026-12-10
证据基线：本目录 dec_fix_post2.log / dec_fix_post2_probe.log（post2 轮，e3_hit=0、[DEC-E4]×6、d_e2=0）。

## 1. E4 条件链（行级）
触发链：
- gcm_ctl.sv:321-322  w_e4_r_next = i_tag_match_valid && (i_tag_match_sid==w_cur_sid) && !i_tag_match && (w_state==ST_CTL_CMP)
- gcm_ctl.sv:291/:297  DEC 尾拍 FLUSH→ST_CTL_CMP，仅 `w_match_vld[w_cur_sid]` 才收口 DONE
- 比对脉冲源 ghash_core.sv:643-648  `if (w_tag_done_r && w_tag_exp_v) o_tag_match<=(o_tag_calc==w_tag_exp_r)`，**双就绪后按到达序一次性配对**
- 期望 Tag 锁存 ghash_core.sv:205-206/:555-558  **单一寄存器 w_tag_exp_r/w_tag_exp_v，无 SID 字段**（M5 口 :92-93 本就无 exp sid 口；sm4_gcm_top.sv:702/:795 o_tag_exp_sid 悬空=P-2 已知），`i_tag_exp_valid` 即**盲覆写**——v=1 期间第二个 exp 到达即丢前一个
- 反压缺口 gcm_ctl.sv:593 `o_exp_tag_ready=1'b1` 恒通，与 :65 口注释"sid 不匹配=迟到/早到时反压"**相悖**（契约未实现）；gcm_axis_if.sv:1157-1160/:1396-1404 DEC exp-tag FIFO 无节拍 1 /个 全放行
- 后果：TB 回环按包序送 exp tag（tb_tp_measure.sv:336-341/287-290），ENC 比 DEC 先 1~1.5 包（exp k+1 于 ENC desc deq 即到达）→ calc k 与 tag k+1 对

## 2. Tag 配对逐包对账（dec_fix_post2_probe.log 时间戳推演）
| DEC包 | input SOP | 比对拍(E4) | 对时 w_tag_exp_r 容 | exp 锁存时刻(ENC desc deq) | 判定 |
|---|---|---|---|---|---|
| 0 | 10570 | 16723 E4 | **tag1**（tag0@~10565 被覆写丢失） | tag1@14705 | calc0 vs tag1 配 |
| 1 | 16726 | 20884 E4 | tag2 | 20878 | calc1 vs tag2 失配 |
| 2 | 20887 | 27057 E4 | tag3 | 27051 | calc2 vs tag3 失配 |
| 3 | 27060 | 33212 E4 | tag4 | 33192 | calc3 vs tag4 失配 |
| 4 | 33215 | 39367 E4 | tag5 | 37361 | calc4 vs tag5 失配 |
| 5 | 39370 | 43540 E4 | tag6 | 43534 | calc5 vs tag6 失配 |
| 6 | 43543 | **无比对** | exp 已断供（7 个 tag：丢 1 用 6） | — | ST_CTL_CMP 永等 w_match_vld → 滞留（PDEC inflight=1 定） |
签名自洽：恰好 6 配 + 第 7 包无比对滞留 = 错位一位（off-by-one）配对的完整指纹。

## 3. 假设裁决
- ① Tag 配对/序错位：**成立（根因）**——到达序配对 + 寄存器盲覆写 + ready 恒 1 无反压，链路无 SID 校验（M5 无口）。
- ② DEF-5 J0 重触发族：**否（本例排除）**。w_j0_enc 按 sid 锁存（ghash_core.sv:548-550/:627），本 smoke 每包单次 J0 注入、per-sid inflight≤1，无覆写窗口；且若 DEC calc 值被污染而配对正确，应 7 包全失配且第 7 包仍出比对（不滞留）——与观察（6+滞留）矛盾。
- 与 byp XOR（D-3）同根？**否，非同根**。D-3 余是 M7 输出装配族（gcm_axis_if ST_OUT_CHECK 单拍洞/包界错位，:876-879/:1244-1246），本例 7 包 byp=0 未走 byp 路径，且包界/数据装配对账（PDESC/PWR）全程正确；两者同属"配对/序"类但不同链（exp-tag 配对链 vs 数据装配链），不并案。**但 E4 与 DEC 第 7 包滞留/join 挂起系同一案**（①一案收两症状）。
- 附注：TB-DEC-PAIR 单"孤儿期望污染下一向量"与此同源——M5 比对结构性缺陷（无 sid、无防覆写），当时判"TB 侧缺陷"的结论建议复议。

## 4. 修复方案（仅建议，未执行；gcm_ctl.sv 小刘在改需协调）
- P1 ghash_core：w_tag_exp_r → 按 sid 列锁存（仿 w_j0_enc :549），比对侧按 w_pkt_sid_r 选 exp，消灭跨包覆写；或 1 深 per-pair 配对 FIFO。
- P2 gcm_ctl.sv:593：实现 :65 注释契约——exp sid 与在途包不符时 o_exp_tag_ready=0 压（注意与小刘 DEF-6 改动避让）。
- P3（可选）M7 exp-tag FIFO 出队改为按包比对事件节拍，不再 1 拍/个放行。
预测闭环判据：dec_done=7、[DEC-E4]=0、第 7 包不滞留、join 不挂。

## 5. 险
- 修复后需回归确认误配对消除且迟到/早到用例（U-2/U-3）仍过；单测 TB-DEC-PAIR 期从"TB 缺陷"转为契约复核。
- w_j0_enc 型单寄存器结构在 inflight[sid]>1（同 SID 重叠包）下仍是潜在污染源，本轮未触发，留观。
- 本定位基于 post2 探针时间戳+RTL 静态推演，未加新探针/波形；若修复后仍 E4，需波形核对 exp 锁存拍（w_tag_exp_v 写时刻）。