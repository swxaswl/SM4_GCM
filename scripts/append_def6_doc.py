# -*- coding: utf-8 -*-
"""append_def6_doc.py — DEF-2026-12-09-6 缺陷单追加「定案与修复」段（保编码）"""
import os

LROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
P = os.path.join(LROOT, "doc", "defect_DEF-2026-12-09-6_tail_packet_stranding.md")

raw = open(P, "rb").read()
for enc in ("utf-8", "gbk", "gb18030"):
    try:
        raw.decode(enc)
        print("encoding:", enc)
        ENC = enc
        break
    except UnicodeDecodeError:
        continue

SECTION = """
## 8. 定案与修复（2026-12-10，小刘，D-2026-12-10-6 事 1/2）

### 8.1 判别探针（1 点判别，自有探针流程，TB 零改动）
`ifdef DEF6B_PROBE` 临时块打点于 gcm_ctl.sv（HB 周期 2000 拍采 w_bf_cnt/w_ks_cnt/w_head_need/w_wr_enc_words_cnt（层级引用）+ 事件 SOP/PKS/TLA/TLP/KSD/ADVZ），跑毕整体删除；GCM PPS=2 短测复现 DEF-6。证据：sim/logs/20261210_def6b_probe/（tp_def6b_probe.log）。

**判别（C1 系定案，C2 排除）**：p8 滞留稳态 `bf=25 ks=16 need=64 wrw=999`（words=999<1024、TLAST 未达写口≠C2 的 1024）；算术闭合：p8 入账 1024 组−被清 25 组=999×64=63936B，beat1..999 消费 48+998×64=63920B，残 16B（=alen）<64=beat1000 need ⇒ 冻结，与探针逐项吻合。
- **C1-a 实锤**（:833-835 前包清零竞态，直接冻结因）：`[D6P-TLP] cyc=43533 ... ksp_d=25`——p7 包尾收口清零拍，p8（SOP@43356）已入账 **25 组**被整段吞掉；
- **C1-b 实锤**（:729 sid 滤波丢在途组，上游因）：`[D6P-KSD]` **25 次**丢组（包界 3/5/3/3/3/5/3）——收口包尾组回流被丢，各包包尾靠“借用下一包组”才收口（错字节，GCM XOR 尾部失配隐患），并把 p7 的 TLP 拖后约 361 拍，放大 C1-a 清零量至 25 组；
- **C1-c 排除**：`[D6P-ADVZ]=0`、advin=advout=8192 全发；`w_adv_last_q2` 域无关（M4 gcm_ctr 不消费 i_blk_last）。

**口径修正（同步小孙）**：「p8 仅 1 拍受理」系探针仅打 SOP/TLAST 两点的静默误读——实测 p8 全 1024 拍受理（TLA@49491）、res 侧 999 拍出、卡 beat1000 起 25 拍。

### 8.2 修复（仅 gcm_ctl.sv，最小 diff）
1. **C1-b**（:729）：M3 回流带记录 sid，放行「当前包 **或** BF 队头在排包」（w_bf_sid[w_bf_rp]，BF 空不放行防收口后残渣回流）——串行 FSM 下回流序=BF 写序=消费序，恒对齐；
2. **C1-a**（:833-835）：清零改「**在途组入账后再清**」——SOP epoch 给 BF 拍打标（w_bf_ep），w_ks_keep 计数 epoch≠队头的已入账组；收口拍仅丢残留 R=cnt−keep（rp=新组起点、cnt=keep、wp 随写口）。keep=0（下一包未入账）**退化为原全清语义**。

### 8.3 自证推演（p8 TLAST 拍逐拍表；修后不跑仿真，统一复测小孙执行）

| 拍序（cyc，实测锚点+推演） | 事件 | ks_cnt | wp/rp | 判定 |
|---|---|---|---|---|
| 43359/43365/43371 | p7 尾组 #1022-1024 回流 | — | — | 修后按 w_bf_sid 队头 sid **放行入账**（修前 KSD 丢） |
| ~43360/43366/43372 | p7 beat1022/1023/1024 弹出（吃自己的尾组） | 80→16 | 递增 | 不再借用 p8 组；**TLP 提前至 ~43372**（修前 43533） |
| 43372（TLP，case B） | 包尾清零：keep=0（p8 首组 43391 才回） | 0 | rp=wp_end | 全清=旧语义（**DEF-4 ② 包尾场景逐拍等价**） |
| 43391+6k（k=1..1024） | p8 组 #1..#1024 逐组入账 | +64/组 | wp+64 | 无丢组（C1-b 修）/无清除吞（C1-a 修） |
| ~49530（beat1024） | p8 TLAST 弹出：pushed 65536−consumed 65520 | 80→16 | — | **words=1024 到写口→desc push→8 包出** |
| 49531（p8 TLP，case B） | 全清收口 | 0 | — | TP-MEAS 可出数（远早于 50ms 超时） |

竞态窗（case A，TLP 被 i_res_tready 反压拖后、下一包组已入账）不变量：keep=下一包入账字节 ⇒ 清零后 rp=其组起点、cnt=keep，**在途组保留零丢失**；同拍 push（DEF-4 ①域）：rp=wp、cnt=64、wp+64 与原逐拍一致。

### 8.4 双门
vlogan（remote_vlogan_check_m6.py）EXIT=0、Error=0（sim/vlogan_m6/vlogan_m6.log）；verilator lint（remote_lint_check_m6.py）EXIT=0、UNDRIVEN/UNUSED/WARN 全 0（sim/vlogan_m6/lint_gcm_ctl.log）。探针块已整体删除，交付 diff=修复本体。
"""

EOL = "\r\n" if b"\r\n" in raw else "\n"
with open(P, "ab") as f:
    f.write(SECTION.replace("\n", EOL).encode(ENC))
print("appended", len(SECTION), "chars")
