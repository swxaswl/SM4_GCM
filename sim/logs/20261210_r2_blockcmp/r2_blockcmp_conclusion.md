# R2 GHASH 块流三方对拍——阶段归档（D-2026-12-10-17，小刘，35min 预算内）

## 状态：TB 探针已就绪 + golden 基参数已证伪；块流仿真被 urt2 长链占用阻塞（未跑成）

## 已完成
1. **TB 探针（+TP_PROBE，纯观测，只改 tb/feature/tb_tp_measure.sv）**：
   - `[GBLK] side=E/D pkt= sid= idx= kind=D/L/J0/EJ0 blk=hex`：u_ghash_enc/dec 入块流
     （消费拍 `i_blk_adv && o_blk_ready` 4 块/拍掩码展开）+ 长度块（u_ghash_*.w_len_blk
     tlast 拍采样）+ J0（gcm_ctr o_j0 上升沿）/ E_K(J0)（1 拍脉冲）。
   - `[COUT] pkt= sid= beat= keep= last= user= data=`：ENC 输出拍（=capA 捕获源=DEC 回放输入）。
2. **golden 基参数证伪（本轮实锤）**：e4_golden_check.py:100 / e4_golden_variants.py:49
   IV_INIT_W2 笔误 `33333333`，TB 实录（[AXI-WR] 118/158/198/1d8 <= 33330000）为 `33330000`。
   - 旧 IV 精确复现 E4 golden（sid2 sp0=774c9cd7… / sp1=72a6ba39…）→ 管线自证无误。
   - **实录 IV 复算（r2_golden_recalc.py）全 8 包 ENC/DEC 双不中**；实录 IV 下扩变体
     （KEY 字序 3 × IV 字序 2 × CTR 起点 2 × sp 偏移 2 × AAD 2 × 块内字节序 2 = 96 配置 ×2 sp）
     **仍零命中（r2_golden_variants2.py）**。
   - 推论：E4「48 变体零命中」结论作废（整组跑在错 IV 上）；但换实录 IV 仍双不中 →
     ENC/DEC calc 链与标准 SM4-GCM（实录 KEY/IV、TB 实录明文）**三方互斥维持**，
     结构性判断不变：必有一错或双错，分歧块定位必须靠块流逐块对拍。
3. **附带核对（RTL 只读）**：u_ctr_enc/u_ctr_dec 为同构同源（同 i_iv_wr/i_iv_init 广播、
   J0={IV,CNT_J0=1}、首 CTR 块={IV,2}、每包启动 IV+1 且 iv_wr 同拍优先）——计数起点/
   递增事件两侧无分歧；ghash TUSER 切分 [47:40]=AAD_LEN/[39:4]=PKT_LEN 与 TB 发包口径
   （alen=16 ⊂ plen=65536）一致，长度块={aad_bits||data_bits}。两处嫌疑排除。
   行级喂给点候选聚焦：gcm_ctl o_gh_blk_data 喂给源（w_hold_data 语义，ENC 密文
   XOR 点前/后）——待 [GBLK] vs [COUT] 对拍裁决。

## 阻塞与已尝试
- 远端脚本 scripts/remote_r2_blockcmp_probe.py：pgrep simv 门检出 urt2 长链
  （PPS=300×2 + byp smoke，nohup 链，flag=sim/vcs_work/log/urt2.flag）正在跑
  （t≈18ms/首条），等待 10min 无 flag（链未完）按防重链冲突要求**停，未 make/未重建 simv**
  （重建会换掉 urt2 链后续要 exec 的 simv 二进制，且 def3_probe.log 同名冲突）。
- 门首版 flag 路径查错（urt2.flag 实际在 sim/vcs_work/log/）已修正。
- 失败计数：无命令级失败（门为设计内等待）；受预算限制未二次投递。

## 下一步（待 urt2.flag 出现后执行，脚本已就绪）
1. `python scripts/remote_r2_blockcmp_probe.py`（门已带正确 flag 路径；同步 TB→编译→
   GCM PPS=2 +TP_PHASES=AB +TP_PROBE→回传 sim/logs/20261210_r2_blockcmp/）。
2. 三方块流对拍（ENC [GBLK] vs DEC [GBLK] vs [COUT] capA）定位第一分歧块与分歧侧；
   golden 逐块（实录 KEY/IV + TB 明文实录 + [COUT] 密文）对拍定 H 块/E_K(J0)/AAD/密文/长度块。

## 风险
- ENC/DEC calc 双不中 golden 仍受「激励→DUT 块内字节映射」残余不确定影响（变体扫描已覆盖
  字序/偏移/CTR 起点/AAD 口径 96 配置，未覆盖 AAD 起点在流内位置、PKT_LEN 含/不含 AAD 口径）；
- 小豪 R1 在改 gcm_ctl.sv：远端 RTL md5 记录于 rtl_md5.json，重跑前需确认其改动已定版
  （否则块流对拍基线漂移）；
- urt2 长链占用期间不得动 vcs_work（防重链冲突红线）。