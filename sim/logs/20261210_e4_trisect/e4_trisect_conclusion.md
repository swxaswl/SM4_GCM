# E4 三分定位归档（D-2026-12-10-16，2026-12-10，小豪）

- 激励：与 D-10-15 二分完全一致（GCM +TP_DIST=FIXED +TP_SEED=1 +TP_PHASES=AB +TP_PPS=2 +TP_PROBE，N=4 流 stride-3 交错，64KB 定长包）
- 手段：tb_tp_measure.sv 加 +TP_PROBE 门控三分打点（纯观测、RTL 零改动、md5 校验一致）：
  - [TP-W] 点A写侧源头：gcm_ctl(ENC) i_gh_tag_valid 拍（gcm_ctl:431-433 w_tag_reg 写入值/sid）
  - [TP-R] 点A读出拍：M7 写侧 w_wr_enc_tag 锁存（=gcm_ctl:640 o_res_tag=w_tag_reg[sid] 读出，gcm_axis_if:857/879 desc 锁存）
  - [TP-A] 点A：M7 ENC Tag FIFO 推入值（w_tag_enc_push，desc tag 字段）
  - [TP-B] 点B：M7 Tag 口出口（TB 端口捕获拍 tag_enc_valid&&ready）
  - [TP-CP]/[TP-CR] 点C：TB 队列存入/回放取出值（tagA_q push / tag_driver pop）
  - [CCALC]/[CEXP]/[CTAG]：DEC 侧 calc/exp/比对（沿用 D-10-15）
- 编译：make flists run_analysis run_elaboration 全链；RTL 4 文件 md5 一致零改动。
- 文件：def3_probe.log（探针）、e4_trisect.log（run log）、remote_e4_trisect_probe.py、
  e4_golden_check.py（Python SM4-GCM golden，过 GmSSL GCM-D01 TAG/H 全等验证）、e4_golden_variants.py

## 三点对账表（A=W写→R读→A推入，B=出口，C=存/取；值全 32h）

| pkt | sid | [TP-W] ENC calc (cyc) | [TP-R] 读出 (cyc) | A(推入) | B | C(存/取) | DEC calc [CCALC] | 裁决 |
|---|---|---|---|---|---|---|---|---|
| 1 | 0 | 2ab6055d…4819 (10518) | 2ab6… (10537) | 2ab6… | 2ab6… | 2ab6… | 1b67bfab…9ff9 | A=B=C |
| 2 | 3 | 71704428…f60f (14625) | 7170… (14634) | 7170… | 7170… | 7170… | a6706aa6…83e9 | A=B=C |
| 3 | 2 | 714d810b…a4d4 (20780) | 714d… (20787) | 714d… | 714d… | 714d… | eda451d6…794ce | A=B=C |
| 4 | 1 | 2b680e9e…07be (26935) | 2b68… (26948) | 2b68… | 2b68… | 2b68… | 12dadfc8…a892 | A=B=C |
| 5 | 0 | d08e6e36…fbf5 (33090) | d08e… (33097) | d08e… | d08e… | d08e… | 8909e696…8d2f1 | A=B=C |
| 6 | 3 | ec2f190b…8f7a (37197) | ec2f… (37214) | ec2f… | ec2f… | ec2f… | c7bff75c…1507a | A=B=C |
| 7 | 2 | **8539d6fe…ee88 (43352)** | **714d… (43347，早于写 5 拍)** | 714d… | 714d… | 714d… | fc9bb30c…9d92 | **R<W 竞态：读到 pkt3 残留** |
| 8 | 1 | d9118cbc…2eb7 (49507) | d911… (49520) | d911… | d911… | d911… | fd6ed7f6…7b3b | A=B=C |

## 裁决

1. **三分：A=B=C 全 8 包同值**（M7 Tag FIFO 值链纯 FIFO 忠实、TB 捕获/存储/回放忠实）→
   错值源头在 **ENC tag 生成侧（点 A 上游）**。M7 值链与 TB 捕获嫌疑排除。
2. **exp 同值重复（pkt3/pkt7=714d…）行级源头**：gcm_ctl.sv:640 `o_res_tag=w_tag_reg[w_bf_sid]` 读出拍
   （[TP-R] cyc=43347，经 gcm_axis_if:857/879 desc 锁存）**早于** gcm_ctl.sv:432
   `w_tag_reg[i_gh_tag_sid]<=i_gh_tag_calc` 写入拍（[TP-W] cyc=43352）5 拍 →
   pkt7 读到 pkt3 的 per-sid 残留值（w_tag_reg[2] 粘滞）。其余 7 包写先于读 7~19 拍。
   竞态条件=ENC ghash tag 提交晚于结果流尾拍出清（本交错调度下仅 sid=2 第 2 包命中）。
3. **新实锤：ENC calc 链 ≠ DEC calc 链全 8 包**（集合不相交：2ab6/7170/714d/2b68/d08e/ec2f/8539/d911
   vs 1b67/a670/eda4/12da/8909/c7bf/fc9b/fd6e）——"calc 侧对"不能自证，**双错未排除**。
4. **golden 对拍（Python SM4-GCM，管线过 GmSSL GCM-D01 TAG/H 全等验证）**：
   sid=2 sp=0 → 774c9cd7…fca5；sp=1 → 72a6ba39…3fae——**与两链皆不符**（ENC pkt3=714d、DEC pkt3=eda4）。
   映射变体扫描 e4_golden_variants.py：KEY 字序 3 × IV 字序 2 × IV 偏移 2 × CTR 起点 2 × AAD 2
   = 48 组合**零命中**。残余不确定=块内字节序/激励→DUT 字节映射未证。
   **推论：ENC calc 链与 DEC calc 链必有一错（或双错）**——两链同数据（回放忠实已证）不同值，
   结构性互斥；golden 想命中需下一轮 dump ghash 块流对拍（超出本轮 30min 预算）。
   错源候选（ENC/DEC 路径差异项）：① ENC ghash 数据喂给（密文 XOR 点前/后）②
   u_ctr_enc/u_ctr_dec IV 计数事件分歧 ③ 两侧 TUSER 段切分差异。

## 修复方案（不执行，交经理裁决）

- R1 exp 同值重复：gcm_ctl 读写竞态——tag 读出须等 i_gh_tag_valid 提交后放行（如 ST_CTL_TAG 前
  增加 tag_vld 等待/或 o_res_tag 改为旁路 i_gh_tag_calc 直供）；
- R2 ENC/DEC calc 不一致 + golden 不符：需下一轮独立定位（ghash 数据喂给/J0/长度块口径），
  不在本轮三分范围。

## 风险

- golden 映射（块内字节序/KEY-IV→SM4 字序）未证，"两链皆错"不能定量定案；但"calc 不可自证、
  必有一错"不受映射影响（两链互斥为结构性证据）。
- R1 竞态与 R2 值链错误并存：修 R1 后 E4 仍会全失配（exp 值仍错），须 R2 一并闭环。
- 已修勿动项（ghash_core P1 FIFO、gcm_ctl DEF-6/4/2、gcm_axis_if）本轮零改动、md5 校验一致。
