# DEF-2026-12-08-4 零气泡用例 FAIL 基线记录（TC-M6-11~13）

- 日期：2026-12-08 | 作者：小孙（仿真验证）| 用途：小刘 RTL 修复后复跑对照
- 基线 RTL：rtl/gcm_ctl/gcm_ctl.sv md5=baca86a6ea6ff04ac017b54b6339cea1（本地=服务器，未修版）
- 环境：10.10.30.100 VCS V-2023.12 / `make run TB=tb_unit_gcm_ctl`；日志本目录 simv_tb_unit_gcm_ctl.log
- TB：tb/unit/tb_unit_gcm_ctl.sv 增补 send_beat_nb/send_pkt_nb（valid 连续不拉低，
  包内/包间零气泡）+ TC-M6-11~13；独立 nb_err 通道，既有 TC-M6-1~10 判据零改动。

## 基线结果（修复后转 PASS 用）
| 用例 | OBSERVED（未修 RTL） | EXPECT（修复后判据） | 差异点 |
|---|---|---|---|
| TC-M6-11 零气泡 2 拍包×2 | acc=4 gh=4 gh_tlast=2 res=1 res_tlast=0 fsm=001 | acc=4 gh=4 gh_tlast=2 res=4 res_tlast=2 fsm=001 | res 流只出 1 拍且 0 个 TLAST |
| TC-M6-12 零气泡 REJ 3 拍+探针 2 拍 | acc=5 gh=2 gh_tlast=1 res=1 res_tlast=0 | acc=5 gh=2 gh_tlast=1 res=2 res_tlast=1 | res 少 1 拍、TLAST 丢失 |
| TC-M6-13 零气泡混合（正常/REJ/旁路） | acc=6 gh=2 gh_tlast=1 res=1 res_tlast=0 | acc=6 gh=2 gh_tlast=1 res=4 res_tlast=2 | res 4 拍→1 拍、0 个 TLAST，framing 污染 |

## 现象定性（与预判差异，供定位参考）
- 预判症状（decision_log 2026-12-08）为「GHASH 侧 TLAST 被吞 / REJ 孤儿拍入 GHASH」；
  实测 **GHASH 侧全部符合预期**（gh/gh_tlast 计数三用例均正确，无孤儿拍入 GHASH）。
- 断点集中在 **BF(res) 侧**：零气泡下第 2 拍起不再写 BEAT_FIFO（res 只出 SOP 首拍、
  无 TLAST 拍出流）；REJ 第 2/3 拍亦未见入 GHASH，但探针包 res 拍缺失——
  疑为 SOP 译码/accept 对 back-to-back 第 2 拍的 BF 写入口径缺口（DEF-4 同族）。
- FSM 未堵死（三用例均回 IDLE=001）、无 e2/e3 误报、无 tready 超时（TB-WARN=0）。

## 判定口径
- TC-M6-11/12/13 各打印 PASS/FAIL + OBSERVED/EXPECT 对照；汇总行 BUBBLELESS_RESULT。
- 独立 nb_err 计数，不并入 err_cnt；既有 TB_RESULT 通道不变（本基线=TB_RESULT: PASS
  + BUBBLELESS_RESULT: FAIL，属预期，勿误判为回退）。
- 修复后复跑 `python scripts/remote_m6_bubbleless.py`，判转 PASS 依据：
  BUBBLELESS_RESULT: PASS 且 TC-M6-1~9 保持 PASS。
- 附带观察（不在本任务范围）：TC-M6-10 本次打印「res 完成」与 DEF-2026-12-08-3
  预期缺陷现象不符，建议复核 DEF-3 前提（见 simv log TC-M6-10 行）。
