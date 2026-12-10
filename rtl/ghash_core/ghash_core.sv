// =============================================================================
// 文件：rtl/ghash_core/ghash_core.sv（一文件一模块）
// 模块：ghash_core —— M5：GHASH / GF(2^128) 乘法（每方向 1 套，4 路乘法器）
// 依据：doc/microarch_v0.3.md §2 M5、§4（Mastrovito 位并行〔②-13 禁原语〕、4 路并行、
//       3 级流水 S1 乘法→S2 约减→S3 累加〔§4.3 逐级寄存，P1 链 3 级切断不合并〕、
//       窗口公式 Y'=(X1^Y)·H4 ^ X2·H3 ^ X3·H2 ^ X4·H〔§4.2〕）；
//       NIST SP 800-38D（GHASH 语义、位序、约减多项式 x^128+x^7+x^2+x+1）；
//       D-2026-12-04-7（AAD ≤255B〔D-7〕、PKT_LEN 36b 字节粒度〔D-7〕）；
//       D-2026-12-04-8（Tag 结果寄存保持）；R-6 方案①（E_K(J0) 经 M3 空闲槽回收，
//       i_j0_* 对齐 M3 o_j0_* 时序契约）；R-M2-3 补排（H=SM4_K(0) 经 M2 预留口供给，
//       H²~H⁴ 本模块内部预计算——微架构 §2 M2 ③ 两可项按任务默认归属，见自审清单）；
//       D-2026-12-07-15（R-M6-1=A 裁决：窗口发射节流模块级→流级，仅限节流逻辑）；
//       doc/naming_dictionary.md（词根表 v1.2）。
// 功能：
//   1) GF(2^128) 乘法：Mastrovito 位并行（部分积列 XOR 树 + 常量矩阵约减，
//      纯 AND/XOR、不可映射 DSP〔§4.1〕）；4 路 × 3 级流水，逐级寄存；
//   2) GHASH 累加：按 i_tuser.AAD_LEN〔47:40〕/PKT_LEN〔39:4〕字节粒度切分流
//      （AAD 段→密文段→长度块；段界块拆「AAD 尾块（零填充）+ 密文首块」〔②-3/U-1〕；
//       非对齐 AAD/尾块零填充；长度块 {aad_bits[63:0],payload_bits[63:0]}〔标准〕）；
//   3) 4 路并行窗口：Y'=(X1^Y)·H4 ^ X2·H3 ^ X3·H2 ^ X4·H；不足 4 块的段尾窗**右对齐**
//      装载（首有效 lane 取 H^k、缺席 lane 输入置 0〔§4.2 掩码关断〕，窗口不跨段）；
//   4) Tag=GHASH 终值 ^ E_K(J0)：ENC 出 o_tag_calc/o_tag_calc_valid（寄存保持至下一
//      次 Tag 计算覆盖〔D-2026-12-04-8〕）；DEC 比对 i_tag_exp→o_tag_match（比对在
//      M5〔§2 M5 ④〕，calc/exp 双就绪拍出比对脉冲；期望 Tag 可早到/迟到〔U-2/U-3〕）。
// 时钟/复位：clk_data 200MHz 单时钟域；rst_data_n 异步低有效、同步释放（释放点在 M1/M9）。
// 跨域：无。i_h_*（M2 域内）、i_j0_*（M3 域内）、i_tuser（M6/M7 域内）均为 clk_data 域；
//       H 幂读取为域内（微架构自审 M5 行）；CDC 落点表 §5 无 M5 项。
// 接口契约：
//   - 输入=推进式（对齐 M3/M4 i_blk_adv 语义）：1 拍 = 4×128b（[0*128 +: 128]=块 0，
//     低地址字节先）+ i_blk_valid 4b 掩码；(i_blk_adv && o_blk_ready) 消费 1 拍；
//     o_blk_ready 为本模块新增节流口（Y 链递推 + 窗口缓冲余量，见下）；
//   - **Y 链递推与发射间隔（流级〔D-2026-12-07-15〕）**：窗口公式 Y'=(X1^Y)… 的 Y
//     回环经 S1→S2→S3 三级寄存，**同流**窗口发射间隔 ≥3 拍（II=3）方可取到前窗 Y'
//     （Y 折叠在 S1 级输入），**跨流不互锁**（流级节流 w_win_gap[0:STREAM_NUM-1]，
//     o_blk_ready_strm[s] 输出流 s 发射许可，M6 i_gh_strm_ready 对接）；故单 GHASH
//     链持续吞吐 = 4 块/3 拍，多流 stride-3 轮转聚合可 1 窗/拍〔M6 并发记录 §4〕
//     （共享 y_acc 跨流对齐要求同流间隔**恰** 3 拍，由 M6 stride-3 调度保证，
//     本模块节流强制 ≥3 为递推安全网），o_blk_ready 反压上游（M6/M7 弹性 FIFO 衔接）。
//     该结构为「4 路×3 级流水 + 窗口公式」冻结结构的固有递推约束，已登记自审清单
//     风险项（缓解选项：3 窗展开 + H⁵~H¹² 幂表 + ≥13 乘积/3 拍，须设计门裁决）；
//   - i_tuser（ICD §3 全字段生效）：SOP=[0]（包起始检测，非 SOP 拍字段不采样）、
//     err=[1]（err=1 的包不进 GHASH→ST_GH_REJ 吞掉至 TLAST〔微架构 异常路径〕，
//     与 M6 ST_CTL_REJ 同语义防御纵深）、SID=[3:2]（包归属流）、
//     AAD_LEN=[47:40]、PKT_LEN=[39:4]；PKT_LEN=AAD+载荷总字节数〔D-7 口径〕，
//     载荷字节=PKT_LEN-AAD_LEN；
//   - i_j0_valid/i_j0_enc/i_j0_sid 对齐 M3 o_j0_*（J0 插槽回收，R-6 方案①）：按 sid
//     锁存 4 份；每包 Y 初值=i_y_init（标准语义 Y=0，集成侧接 0）；
//   - i_h_we/i_h_wdata/i_h_sid = M2 o_h_* 预留口（R-M2-3 补实现）：H 写入后本模块
//     串行小型 GF 乘法器预计算 H²=H·H、H³=H²·H、H⁴=H²·H²（微架构 §2 M2 ③ 备选
//     「专用小型乘法器」，128 拍/次 ×3；换钥低频、吞吐无关〔T-L7 口径〕）；
//     M2 侧换钥路径含固定等待 ≥预计算时长（M2 补口实现，见其头注释）；
//   - i_tag_exp/i_tag_exp_valid：DEC 期望 Tag；比对契约=calc/exp 双就绪后 1~2 拍内
//     出 o_tag_match_valid（1 拍脉冲）+ o_tag_match；ENC 侧不发期望 Tag 即无比对脉冲。
// 数值核对：GF 乘法器/窗口公式对 golden 向量 GCM-D01/D03/D04/D05 的 H/GHASH_Y 逐块
//       比对 PASS（scripts/m5_gf_check.py，2026-12-07，含双实现互证 2006 组）；
//       明细见 doc/m5_ghash_core_rtl_selfcheck.md。
// =============================================================================

module ghash_core
  import sm4_gcm_pkg::*;
(
    input  logic                  clk_data,        // 数据域时钟 200MHz
    input  logic                  rst_data_n,      // 异步低有效、同步释放

    // ---- H 子密钥供给（M2 o_h_* 预留口，R-M2-3 补实现）----
    input  logic                  i_h_we,          // H 写脉冲（1 拍）
    input  logic [BLK_W-1:0]      i_h_wdata,       // H=SM4_K(0^128)
    input  logic [SID_W-1:0]      i_h_sid,         // 目标流

    // ---- GHASH 块流（4 块/拍，对齐 M3/M4 i_blk_adv 语义）----
    input  logic                  i_blk_adv,       // 拍推进（M6 调度，1 拍 = 512b = 4 块）
    input  logic [4*BLK_W-1:0]    i_blk_data,      // 4×128b（[0*128 +: 128]=块 0）
    input  logic [3:0]            i_blk_valid,     // 4 块有效掩码（尾拍截断）
    input  logic                  i_tlast,         // 包末拍
    input  logic [TUSER_W-1:0]    i_tuser,         // TUSER（ICD §3）
    input  logic [BLK_W-1:0]      i_y_init,        // 每包 GHASH 初值（标准接 0）
    output logic                  o_blk_ready,     // 拍接收就绪（Y 链/缓冲余量节流）
    output logic [STREAM_NUM-1:0] o_blk_ready_strm,// 流级窗口发射许可（每流 II=3 满足=1〔D-15〕，M6 i_gh_strm_ready）

    // ---- E_K(J0) 回收（M3 J0 插槽，R-6 方案①，对齐 M3 o_j0_* 时序）----
    input  logic [BLK_W-1:0]      i_j0_enc,        // E_K(J0)
    input  logic                  i_j0_valid,      // 回收有效（1 拍）
    input  logic [SID_W-1:0]      i_j0_sid,        // 所属流

    // ---- GHASH 终值 / Tag ----
    output logic [BLK_W-1:0]      o_y_acc,         // y_acc 累加寄存直出
    output logic [BLK_W-1:0]      o_tag_calc,      // Tag = GHASH_final ^ E_K(J0)（保持）
    output logic                  o_tag_valid,     // Tag 计算完成（1 拍脉冲）
    output logic [1:0]            o_phase,         // 当前相位（AAD/DATA/LEN，观测/ILA 预留）

    // ---- DEC 期望 Tag 比对（比对在 M5〔§2 M5 ④〕）----
    input  logic [BLK_W-1:0]      i_tag_exp,       // 期望 Tag（可早到/迟到〔U-2/U-3〕）
    input  logic                  i_tag_exp_valid, // 期望 Tag 锁存脉冲
    output logic                  o_tag_match,     // 比对结果（1=通过）
    output logic                  o_tag_match_valid // 比对完成（1 拍脉冲）
);

    // =========================================================================
    // 常量（localparam 大写〔规则 §3〕；状态常量 ST_ 前缀，名取微架构 §2 M5 原文）
    // =========================================================================
    localparam logic [2:0] ST_GH_IDLE  = 3'd0;
    localparam logic [2:0] ST_GH_AAD   = 3'd1;
    localparam logic [2:0] ST_GH_DATA  = 3'd2;
    localparam logic [2:0] ST_GH_LEN   = 3'd3;
    localparam logic [2:0] ST_GH_FINAL = 3'd4;
    localparam logic [2:0] ST_GH_REJ   = 3'd5; // err 包拒收（不进 GHASH，吞掉至 TLAST）

    // 段相位编码（AAD/DATA/LEN〔微架构 I/O 行 i_phase 口径〕）
    localparam logic [1:0] PHASE_AAD  = 2'd0;
    localparam logic [1:0] PHASE_DATA = 2'd1;
    localparam logic [1:0] PHASE_LEN  = 2'd2;

    // H 幂预计算小乘法器状态（H²→H³→H⁴）
    localparam logic [1:0] ST_H_IDLE = 2'd0;
    localparam logic [1:0] ST_H_SQ   = 2'd1;
    localparam logic [1:0] ST_H_CU   = 2'd2;
    localparam logic [1:0] ST_H_QR   = 2'd3;

    // GF(2^128) x·1 约减常数：x^128 = x^7+x^2+x+1（系数 0/1/2/7 = 向量位 127/126/125/120）
    localparam logic [BLK_W-1:0] GF_XTIME_R = 128'hE100_0000_0000_0000_0000_0000_0000_0000;

    // =========================================================================
    // 位序约定（与 scripts/m5_gf_check.py 参考模型同构，NIST SP 800-38D）：
    //   块向量 bit[127-i] = 多项式 x^i 系数（byte0 最高位 = x^0）；
    //   乘积列 w_prod[k] = x^k 系数（k=0..254）；约减 x^k -> x^(k-128)·(x^7+x^2+x+1)。
    // =========================================================================

    // =========================================================================
    // H 幂表（每流 H/H²/H³/H⁴）+ 就绪标志（M5 内部预计算〔R-M2-3 归属〕）
    // =========================================================================
    logic [BLK_W-1:0]      w_h_pow   [0:STREAM_NUM-1][0:3];
    logic [STREAM_NUM-1:0] w_h_ready;

    // 串行小型 GF 乘法器（z ^= a[i]·v；v = v·x mod P；128 拍/次）
    logic [BLK_W-1:0] w_mult_a;
    logic [BLK_W-1:0] w_mult_v;
    logic [BLK_W-1:0] w_mult_z;
    logic [6:0]       w_mult_cnt;
    logic [1:0]       w_h_state;
    logic [SID_W-1:0] w_h_sid_r;
    logic [BLK_W-1:0] w_mult_z_next;

    // =========================================================================
    // 字节流重装（段感知）：拍内 64B → GHASH 块（16B/块，段尾零填充，段界拆两块）
    // =========================================================================
    logic [7:0]           w_aad_left;
    logic [PKT_LEN_W-1:0] w_data_left;
    logic [BLK_W-1:0]     w_carry_blk;
    logic [4:0]           w_carry_cnt;
    logic [BLK_W-1:0]     w_len_blk;
    logic                 w_len_emit_r;
    logic                 w_tlast_r;
    logic [SID_W-1:0]     w_pkt_sid_r;
    logic [2:0]           w_state;

    // 重装组合输出（本拍发射 GHASH 块，≤6：段界拆分 5 字节块 + 长度块〔R001 收口拍实测〕）
    logic [BLK_W-1:0] w_rep_blk   [0:5];
    logic             w_rep_last  [0:5];
    logic             w_rep_pkt_last [0:5]; // 〔BUG-M5-C〕1=包末块（长度块）：末窗标记（Tag 触发用）
    logic [2:0]       w_rep_n;
    logic             w_rep_len_emit;   // 本拍发射了长度块

    // =========================================================================
    // 窗口组装寄存（≤9 块 = 无段尾残留 ≤3 + 单拍 rep ≤6〔R002 反压死锁实测〕；
    // §2 M5「尾窗/段界暂存」；S1 前 mux/拼接寄存边界）
    // =========================================================================
    logic [BLK_W-1:0] w_asm_blk  [0:8];
    logic             w_asm_last [0:8];
    logic             w_asm_pkt_last [0:8]; // 〔BUG-M5-C〕w_rep_pkt_last 组装镜像（末窗判定）
    logic [3:0]       w_asm_cnt;

    // 窗口发射判定（右对齐、不跨段、每流 II=3 间隔〔D-15 流级节流〕）
    logic [2:0] w_win_k;
    logic       w_win_issue;
    logic [1:0] w_gap;          // 当前流（w_pkt_sid_r）发射间隔组合镜像（发射门共用，TB 调试口兼容）
    logic [1:0] w_win_gap [0:STREAM_NUM-1]; // 流级 Y 链发射间隔（每流发射后 2 拍不可再发射 ⇒ 同流 II=3）

    // =========================================================================
    // 窗口寄存（S1 输入边界；Y 折叠在 S1 级输入完成——保 Y 回环恰 3 级 ⇒ II=3）
    // =========================================================================
    logic [BLK_W-1:0] w_r0_blk  [0:3];  // 各 lane 乘法操作数 X（缺席 lane=0）
    logic [3:0]       w_r0_fold;        // 独热：Y 折叠 lane（=首有效 lane）
    logic [1:0]       w_r0_sid;
    logic             w_r0_last;
    logic             w_r0_valid;

    // =========================================================================
    // 3 级流水寄存（S1 乘法 / S2 约减 / S3 累加——P1 链逐级寄存不合并〔§4.3〕）
    // =========================================================================
    logic [254:0]     w_s1_pp_lo [0:3]; // S1：部分积列（操作数低 64b 半）
    logic [254:0]     w_s1_pp_hi [0:3]; // S1：部分积列（操作数高 64b 半）
    logic [1:0]       w_s1_sid;
    logic             w_s1_last;
    logic             w_s1_valid;

    logic [BLK_W-1:0] w_s2_red  [0:3];  // S2：GF 约减结果
    logic [1:0]       w_s2_sid;
    logic             w_s2_last;
    logic             w_s2_valid;

    logic [BLK_W-1:0] w_y_acc;          // S3：y_acc 累加寄存

    // Tag / 比对
    logic [BLK_W-1:0] w_j0_enc [0:STREAM_NUM-1];
    logic             w_tag_done_r;     // Tag 已算出、待比对（ENC 侧保持无害）
    // 〔E4 P1 修复〕期望 Tag 包序 FIFO（深 8 ≥ exp 在途上限〔M7 DEC exp-FIFO 同源〕；
    //   exp 按到达序压入、比对按包序弹出 ⇒ calc k↔tag k，消除单寄存器盲覆写 off-by-one）
    logic [BLK_W-1:0] w_exp_fifo [0:7];
    logic [2:0]       w_exp_rd_ptr, w_exp_wr_ptr;
    logic [3:0]       w_exp_cnt;
    wire [BLK_W-1:0]  w_tag_exp_r = w_exp_fifo[w_exp_rd_ptr]; // 比对读口=FIFO 头（契约时序不变）
    wire              w_tag_exp_v = (w_exp_cnt != 4'd0);
    wire              w_exp_push  = i_tag_exp_valid && (w_exp_cnt != 4'd8); // 满丢新防覆写（M5 无 ready 口）
    wire              w_exp_pop   = w_tag_done_r && w_tag_exp_v;

    // =========================================================================
    // 组合：H 幂小乘法器迭代步
    // =========================================================================
    always_comb begin
        w_mult_z_next = w_mult_z ^ (w_mult_a[BLK_W-1] ? w_mult_v : {BLK_W{1'b0}});
    end

    // =========================================================================
    // 组合：节流口（拍接收就绪；依赖本拍块流内容与组装余量）
    // =========================================================================
    logic w_beat_use;   // 本拍块流进入 GHASH（REJ 吞噬拍 / err 起始拍除外）
    always_comb begin
        // 〔BUG-M5-C 修复〕ST_GH_LEN 收口拍同样反压（否则吞掉下一包首拍→跨包串扰）
        o_blk_ready = (w_state != ST_GH_FINAL) && (w_state != ST_GH_LEN)
                      && ((w_state != ST_GH_IDLE) || i_tuser[0])
                      && ((w_state == ST_GH_REJ)
                          || (({1'b0, w_asm_cnt} + {2'b00, w_rep_n}) <= 5'd9))
                      && ((w_state == ST_GH_REJ) || !i_tuser[0]
                          || w_h_ready[i_tuser[3:2]]);
    end
    // 〔lint清零 D-2026-12-08-7〕w_beat_use 独立成块：原与 o_blk_ready 同块被 lint
    //   工具合并判定 UNOPTFLAT 假环（i_blk_adv←w_gh_fire→o_blk_ready 反馈）；
    //   实际 o_blk_ready 不依赖 i_blk_adv，拆分后环消失，逻辑不变
    always_comb begin
        w_beat_use  = i_blk_adv && o_blk_ready && (w_state != ST_GH_REJ)
                      && !((w_state == ST_GH_IDLE) && i_tuser[1]);
    end

    // =========================================================================
    // 组合：流级窗口发射许可（D-15；w_win_gap[s]==0 ⇒ 流 s 可发射窗口，
    // M6 stride-3 调度经 i_gh_strm_ready 对接）
    // =========================================================================
    always_comb begin
        for (int s = 0; s < STREAM_NUM; s++)
            o_blk_ready_strm[s] = (w_win_gap[s] == 2'd0);
    end

    // =========================================================================
    // 组合：字节流重装（64B/拍 → GHASH 块；AAD 段先、密文段后、长度块收口；
    // 段界块拆「AAD 尾块（零填充）+ 密文首块」〔②-3/U-1〕）
    // =========================================================================
    logic [BLK_W-1:0]     v_carry;
    logic [4:0]           v_cnt;
    logic [7:0]           v_aad_left;
    logic [PKT_LEN_W-1:0] v_data_left;
    logic [7:0]           v_bdata;
    logic [BLK_W-1:0]     v_len_blk;      // 〔BUG-M5-C〕IDLE SOP 拍现算长度块（w_len_blk 为上包残留）
    always_comb begin
        v_carry     = w_carry_blk;
        v_cnt       = w_carry_cnt;
        // SOP 拍即时装载 TUSER 换算（i_tuser 仅 SOP 采样〔ICD §3〕）
        v_aad_left  = (w_state == ST_GH_IDLE) ? i_tuser[47:40] : w_aad_left;
        v_data_left = (w_state == ST_GH_IDLE) ?
                      (i_tuser[39:4] - {{(PKT_LEN_W-AAD_LEN_W){1'b0}}, i_tuser[47:40]}) :
                      w_data_left;
        // 〔BUG-M5-C〕长度块：IDLE SOP 拍由 TUSER 现算（w_len_blk 为上包残留），其余用 SOP 锁存值
        v_len_blk   = (w_state == ST_GH_IDLE) ?
                      { {53'b0, i_tuser[47:40], 3'b0},
                        {25'b0, (i_tuser[39:4]
                         - {{(PKT_LEN_W-AAD_LEN_W){1'b0}}, i_tuser[47:40]}), 3'b0} } :
                      w_len_blk;
        for (int e = 0; e < 6; e++) begin
            w_rep_blk[e]  = '0;
            w_rep_last[e] = 1'b0;
            w_rep_pkt_last[e] = 1'b0;
        end
        w_rep_n        = 3'd0;
        w_rep_len_emit = 1'b0;

        for (int m = 0; m < 4; m++) begin
            if (i_blk_valid[m]) begin
                for (int b = 0; b < 16; b++) begin
                    // 块 m 字节 b（byte0=块内最高字节）：i_blk_data[m*128 + (15-b)*8]
                    // 〔BUG-M5-A 修复〕取数 lane 下标 (3-m)→m，对齐契约「[0*128 +: 128]=块 0」
                    v_bdata = i_blk_data[m*128 + (15-b)*8 +: 8];
                    if (v_aad_left != 8'd0) begin
                        // AAD 段：入暂存；满 16B 成块；段尽即零填充成块
                        v_carry    = {v_carry[BLK_W-9:0], v_bdata};
                        v_aad_left = v_aad_left - 8'd1;
                        if ((v_cnt == 5'd15) || (v_aad_left == 8'd0)) begin
                            // 〔BUG-M5-D 修复〕append-once：发射追加后的 v_carry（原式重复追加当前字节）；
                            // 尾块右补零 = 左移 8*(15-v_cnt)（满块移 0）〔期望格式 §3.1〕
                            w_rep_blk[w_rep_n]  = v_carry << {(4'd15 - v_cnt[3:0]), 3'b000};
                            w_rep_last[w_rep_n] = (v_aad_left == 8'd0);
                            w_rep_n             = w_rep_n + 3'd1;
                            v_carry = '0;
                            v_cnt   = '0;
                        end
                        else begin
                            v_cnt = v_cnt + 5'd1;
                        end
                    end
                    else if (v_data_left != {PKT_LEN_W{1'b0}}) begin
                        // 密文段：同构（尾块零填充）
                        v_carry     = {v_carry[BLK_W-9:0], v_bdata};
                        v_data_left = v_data_left - {{(PKT_LEN_W-1){1'b0}}, 1'b1};
                        if ((v_cnt == 5'd15) || (v_data_left == {PKT_LEN_W{1'b0}})) begin
                            // 〔BUG-M5-D 修复〕同 AAD 段：append-once + 尾块右补零
                            w_rep_blk[w_rep_n]  = v_carry << {(4'd15 - v_cnt[3:0]), 3'b000};
                            w_rep_last[w_rep_n] = (v_data_left == {PKT_LEN_W{1'b0}});
                            w_rep_n             = w_rep_n + 3'd1;
                            v_carry = '0;
                            v_cnt   = '0;
                        end
                        else begin
                            v_cnt = v_cnt + 5'd1;
                        end
                    end
                end
            end
        end
        // 长度块收口：字节计数耗尽且 i_tlast 已见（PKT_LEN/i_tlast 一致性由 M6 E2 检查）
        // 〔BUG-M5-C 修复〕① IDLE SOP 拍同样可发射（单拍包 SOP+TLAST 同拍必须可达 Tag）；
        // ② tlast 项在 IDLE 只认本拍 i_tlast（w_tlast_r 为上包残留）；
        // ③ 发射块带 w_rep_pkt_last=1（包末块，末窗 Tag 触发用）
        if (((w_state == ST_GH_AAD) || (w_state == ST_GH_DATA)
             || ((w_state == ST_GH_IDLE) && i_tuser[0] && !i_tuser[1]))
            && !w_len_emit_r
            && (v_aad_left == 8'd0) && (v_data_left == {PKT_LEN_W{1'b0}})
            && (i_tlast || (w_tlast_r && (w_state != ST_GH_IDLE))) && (v_cnt == 5'd0)) begin
            w_rep_blk[w_rep_n]      = v_len_blk;
            w_rep_last[w_rep_n]     = 1'b1;
            w_rep_pkt_last[w_rep_n] = 1'b1;
            w_rep_n                 = w_rep_n + 3'd1;
            w_rep_len_emit          = 1'b1;
        end
    end

    // =========================================================================
    // 组合：窗口发射判定（头组规模 = min(4, 首个段尾位 + 1)；不跨段）
    // =========================================================================
    logic [2:0] v_head_k;
    logic       v_head_done;
    always_comb begin
        v_head_k    = 3'd0;
        v_head_done = 1'b0;
        for (int p = 0; p < 4; p++) begin
            if (!v_head_done && (4'(p) < w_asm_cnt)) begin
                v_head_k = 3'(p) + 3'd1;
                if (w_asm_last[p] || (p == 3))
                    v_head_done = 1'b1;
            end
        end
        w_gap        = w_win_gap[w_pkt_sid_r]; // 当前流间隔镜像（发射门/观测共用）
        w_win_k     = v_head_k;
        w_win_issue = v_head_done && (w_gap == 2'd0)
                      && (w_asm_cnt >= {1'b0, v_head_k});
    end

    // S1/S2 组合结果暂存（always_comb 输出 → always_ff 寄存，单一驱动）
    logic [254:0]     w_s1_pp_lo_next [0:3];
    logic [254:0]     w_s1_pp_hi_next [0:3];
    logic [BLK_W-1:0] w_s2_red_next   [0:3];

    // =========================================================================
    // 组合：S1 部分积（4 路 Mastrovito 位并行〔§4.1〕：列 = XOR(AND)，
    // 操作数两半分别折叠（AND+XOR ≤~2 LUT6 层〔§4.3 S1〕））；
    // lane m 常量端 = w_h_pow[sid][3-m]（lane0→H⁴ … lane3→H¹，右对齐窗口功率）
    // =========================================================================
    logic [BLK_W-1:0] w_lane_a [0:3];
    logic [BLK_W-1:0] w_lane_b [0:3];
    logic [254:0]     v_pp_lo;
    logic [254:0]     v_pp_hi;
    always_comb begin
        for (int m = 0; m < 4; m++) begin
            w_lane_a[m] = w_r0_blk[m] ^ (w_r0_fold[m] ? w_y_acc : {BLK_W{1'b0}});
            w_lane_b[m] = w_h_pow[w_r0_sid][3-m];
            v_pp_lo = '0;
            v_pp_hi = '0;
            for (int k = 0; k < 255; k++) begin
                for (int i = 0; i < 64; i++) begin
                    if ((k >= i) && ((k - i) < 128))
                        v_pp_lo[k] = v_pp_lo[k] ^ (w_lane_a[m][127-i] & w_lane_b[m][127-(k-i)]);
                end
                for (int i = 64; i < 128; i++) begin
                    if ((k >= i) && ((k - i) < 128))
                        v_pp_hi[k] = v_pp_hi[k] ^ (w_lane_a[m][127-i] & w_lane_b[m][127-(k-i)]);
                end
            end
            w_s1_pp_lo_next[m] = v_pp_lo;
            w_s1_pp_hi_next[m] = v_pp_hi;
        end
    end

    // =========================================================================
    // 组合：S2 约减（Mastrovito 矩阵约减，双折叠平坦展开；与
    // scripts/m5_gf_check.py 向下折叠算法同构——2026-12-07 数值核对 PASS）：
    //   reduced[j] = w[j] ^ Σ_{k=128..254} w[k]·[j ∈ fold(x^k mod P)]
    //   fold(x^k) = {k-128,k-127,k-126,k-121}；≥128 项二次折叠
    //   （x^(128+m) = x^m+x^(m+1)+x^(m+2)+x^(m+7)，k≤254 ⇒ 二次即止）
    // =========================================================================
    logic [254:0]     v_prod;
    logic [BLK_W-1:0] v_red;
    always_comb begin
        for (int m = 0; m < 4; m++) begin
            for (int k = 0; k < 255; k++)
                v_prod[k] = w_s1_pp_lo[m][k] ^ w_s1_pp_hi[m][k];
            for (int j = 0; j < 128; j++) begin
                v_red[127-j] = v_prod[j];
                for (int k = 128; k < 255; k++) begin
                    if ((k - 128) == j || (k - 127) == j || (k - 126) == j || (k - 121) == j)
                        v_red[127-j] = v_red[127-j] ^ v_prod[k];
                    if ((k >= 249) && ((k - 249) == j || (k - 248) == j
                                       || (k - 247) == j || (k - 242) == j))
                        v_red[127-j] = v_red[127-j] ^ v_prod[k];
                    if ((k == 254) && ((j == 0) || (j == 1) || (j == 2) || (j == 7)))
                        v_red[127-j] = v_red[127-j] ^ v_prod[k];
                end
            end
            w_s2_red_next[m] = v_red;
        end
    end

    // S3 累加和（4 路窗口结果 ⊕）
    logic [BLK_W-1:0] w_s3_sum;
    always_comb begin
        w_s3_sum = w_s2_red[0] ^ w_s2_red[1] ^ w_s2_red[2] ^ w_s2_red[3];
    end

    // 相位观测译码（微架构自审「phase 编码完整」；ILA/M10 观测预留）
    always_comb begin
        case (w_state)
            ST_GH_AAD:   o_phase = PHASE_AAD;
            ST_GH_DATA:  o_phase = PHASE_DATA;
            ST_GH_LEN:   o_phase = PHASE_LEN;
            default:     o_phase = PHASE_AAD;
        endcase
    end

    // =========================================================================
    // 时序逻辑：H 幂预计算 / 重装寄存 / 窗口组装 / 3 级流水 / Tag / 比对 / FSM
    // =========================================================================
    integer p;
    always_ff @(posedge clk_data or negedge rst_data_n) begin
        if (!rst_data_n) begin
            w_h_state    <= ST_H_IDLE;
            w_h_sid_r    <= '0;
            w_h_ready    <= '0;
            w_mult_a     <= '0;
            w_mult_v     <= '0;
            w_mult_z     <= '0;
            w_mult_cnt   <= '0;
            w_aad_left   <= '0;
            w_data_left  <= '0;
            w_carry_blk  <= '0;
            w_carry_cnt  <= '0;
            w_len_blk    <= '0;
            w_len_emit_r <= 1'b0;
            w_tlast_r    <= 1'b0;
            w_pkt_sid_r  <= '0;
            w_state      <= ST_GH_IDLE;
            w_asm_cnt    <= '0;
            for (p = 0; p < STREAM_NUM; p++)
                w_win_gap[p] <= '0;
            w_r0_fold    <= 4'b0001;
            w_r0_sid     <= '0;
            w_r0_last    <= 1'b0;
            w_r0_valid   <= 1'b0;
            w_s1_sid     <= '0;
            w_s1_last    <= 1'b0;
            w_s1_valid   <= 1'b0;
            w_s2_sid     <= '0;
            w_s2_last    <= 1'b0;
            w_s2_valid   <= 1'b0;
            w_y_acc      <= '0;
            w_exp_rd_ptr <= '0;
            w_exp_wr_ptr <= '0;
            w_exp_cnt    <= '0;   // FIFO 体不复位（w_exp_cnt 门控有效性）
            w_tag_done_r <= 1'b0;
            o_y_acc      <= '0;
            o_tag_calc   <= '0;
            o_tag_valid  <= 1'b0;
            o_tag_match  <= 1'b0;
            o_tag_match_valid <= 1'b0;
            for (p = 0; p < 9; p++) begin
                w_asm_blk[p]  <= '0;
                w_asm_last[p] <= 1'b0;
                w_asm_pkt_last[p] <= 1'b0;
            end
            for (p = 0; p < 4; p++) begin
                w_r0_blk[p]      <= '0;
                w_s1_pp_lo[p]    <= '0;
                w_s1_pp_hi[p]    <= '0;
                w_s2_red[p]      <= '0;
                w_j0_enc[p]      <= '0;
                for (int q = 0; q < 4; q++)
                    w_h_pow[p][q] <= '0;
            end
        end
        else begin
            o_tag_valid       <= 1'b0;  // 默认：1 拍脉冲
            o_tag_match_valid <= 1'b0;  // 默认：1 拍脉冲

            // -------------------------------------------------------------
            // H 幂预计算（i_h_we → H² → H³ → H⁴，串行小乘法器 128 拍/次）
            // -------------------------------------------------------------
            if (i_h_we) begin
                w_h_pow[i_h_sid][0] <= i_h_wdata;
                w_h_ready[i_h_sid]  <= 1'b0;
                w_h_sid_r           <= i_h_sid;
                w_mult_a            <= i_h_wdata;
                w_mult_v            <= i_h_wdata;
                w_mult_z            <= '0;
                w_mult_cnt          <= '0;
                w_h_state           <= ST_H_SQ;
            end
            else if (w_h_state != ST_H_IDLE) begin
                w_mult_z   <= w_mult_z_next;
                w_mult_v   <= w_mult_v[0] ? ((w_mult_v >> 1) ^ GF_XTIME_R) : (w_mult_v >> 1);
                w_mult_a   <= {w_mult_a[BLK_W-2:0], 1'b0};
                w_mult_cnt <= w_mult_cnt + 7'd1;
                if (w_mult_cnt == 7'd127) begin
                    w_mult_cnt <= '0;
                    case (w_h_state)
                        ST_H_SQ: begin
                            w_h_pow[w_h_sid_r][1] <= w_mult_z_next;
                            w_mult_a   <= w_mult_z_next;
                            w_mult_v   <= w_h_pow[w_h_sid_r][0];
                            w_mult_z   <= '0;
                            w_h_state  <= ST_H_CU;
                        end
                        ST_H_CU: begin
                            w_h_pow[w_h_sid_r][2] <= w_mult_z_next;
                            w_mult_a   <= w_h_pow[w_h_sid_r][1];
                            w_mult_v   <= w_h_pow[w_h_sid_r][1];
                            w_mult_z   <= '0;
                            w_h_state  <= ST_H_QR;
                        end
                        default: begin // ST_H_QR：H⁴=H²·H²
                            w_h_pow[w_h_sid_r][3] <= w_mult_z_next;
                            w_h_ready[w_h_sid_r]  <= 1'b1;
                            w_h_state  <= ST_H_IDLE;
                        end
                    endcase
                end
            end

            // -------------------------------------------------------------
            // E_K(J0) 回收锁存（对齐 M3 o_j0_* 时序契约，R-6 方案①）
            // -------------------------------------------------------------
            if (i_j0_valid) begin
                w_j0_enc[i_j0_sid] <= i_j0_enc;
            end

            // -------------------------------------------------------------
            // 期望 Tag 锁存（可早到/迟到〔U-2/U-3〕）：包序 FIFO 压入/计数
            // -------------------------------------------------------------
            if (w_exp_push) begin
                w_exp_fifo[w_exp_wr_ptr] <= i_tag_exp;
                w_exp_wr_ptr             <= w_exp_wr_ptr + 3'd1;
            end
            if (w_exp_push && !w_exp_pop)      w_exp_cnt <= w_exp_cnt + 4'd1;
            else if (w_exp_pop && !w_exp_push) w_exp_cnt <= w_exp_cnt - 4'd1;

            // -------------------------------------------------------------
            // 包级 FSM（状态名取微架构 §2 M5 原文）
            // -------------------------------------------------------------
            case (w_state)
                ST_GH_IDLE: begin
                    if (i_blk_adv && o_blk_ready && i_tuser[0]) begin
                        if (i_tuser[1]) begin
                            // 〔BUG-M5-C 修复〕单拍 err 包（SOP+TLAST 同拍）吞毕直接回 IDLE；
                            // 原式一律进 ST_GH_REJ→等下一拍 TLAST→吞掉下一包（跨包串扰）
                            if (i_tlast)
                                w_state <= ST_GH_IDLE;
                            else
                                w_state <= ST_GH_REJ; // err 包不进 GHASH〔微架构 异常路径〕
                        end
                        else begin
                            w_pkt_sid_r  <= i_tuser[3:2];
                            w_y_acc      <= i_y_init;   // 每包 Y=0〔标准〕：集成侧 i_y_init=0
                            // 〔BUG-M5-B 修复〕按 SOP 拍实际消耗提交（rep 已消费本拍字节，
                            // 原式按 TUSER 原值重装、不提交递减结果→后续拍字节被二次切分）
                            w_aad_left   <= v_aad_left;
                            w_data_left  <= v_data_left;
                            w_carry_blk  <= v_carry;
                            w_carry_cnt  <= v_cnt;
                            w_len_blk    <= v_len_blk;
                            w_len_emit_r <= w_rep_len_emit;
                            w_tlast_r    <= i_tlast;
                            // 〔BUG-M5-C 修复〕单拍包（SOP+TLAST 同拍）本拍已发长度块，
                            // 直接收口 ST_GH_LEN（原式只迁 ST_GH_AAD→等下一拍→单拍包死等）
                            if ((v_aad_left == 8'd0) && (v_data_left == {PKT_LEN_W{1'b0}})
                                && i_tlast && (v_cnt == 5'd0))
                                w_state      <= ST_GH_LEN;
                            else
                                w_state      <= ST_GH_AAD;
                        end
                    end
                end

                ST_GH_REJ: begin
                    // err 包拒收：吞掉至 TLAST、不进 GHASH（与 M6 ST_CTL_REJ 同语义，
                    // 防御纵深；报错/计数归 M6/M10）
                    if (i_blk_adv && o_blk_ready && i_tlast)
                        w_state <= ST_GH_IDLE;
                end

                ST_GH_AAD, ST_GH_DATA: begin
                    if (i_blk_adv && o_blk_ready) begin
                        w_aad_left   <= v_aad_left;
                        w_data_left  <= v_data_left;
                        w_carry_blk  <= v_carry;
                        w_carry_cnt  <= v_cnt;
                        w_tlast_r    <= w_tlast_r || i_tlast;
                        w_len_emit_r <= w_len_emit_r || w_rep_len_emit;
                        if (v_aad_left == 8'd0 && v_data_left == {PKT_LEN_W{1'b0}}
                            && (i_tlast || w_tlast_r) && v_cnt == 5'd0)
                            w_state <= ST_GH_LEN;
                        else if ((v_aad_left == 8'd0) && (w_state == ST_GH_AAD))
                            w_state <= ST_GH_DATA;
                    end
                end

                ST_GH_LEN: begin
                    w_state <= ST_GH_FINAL;
                end

                ST_GH_FINAL: begin
                    // 末窗 S3 提交：Tag = GHASH_final ^ E_K(J0)（保持至下次计算覆盖〔D-8〕）
                    if (w_s2_valid && w_s2_last) begin
                        o_tag_calc   <= w_s3_sum ^ w_j0_enc[w_s2_sid];
                        o_tag_valid  <= 1'b1;
                        w_tag_done_r <= 1'b1;
                        w_len_emit_r <= 1'b0;  // 〔BUG-M5-C〕清本包长度块已发射标志
                        w_state      <= ST_GH_IDLE;
                    end
                end

                default: begin
                    w_state <= ST_GH_IDLE;
                end
            endcase

            // -------------------------------------------------------------
            // Tag 比对（calc/exp 双就绪；与 FSM 并行，ENC 侧无期望 Tag 则不触发）
            // -------------------------------------------------------------
            if (w_tag_done_r && w_tag_exp_v) begin
                o_tag_match       <= (o_tag_calc == w_tag_exp_r);
                o_tag_match_valid <= 1'b1;
                w_exp_rd_ptr      <= w_exp_rd_ptr + 3'd1; // 包序弹出（配对不乱序）
                w_tag_done_r      <= 1'b0;
            end

            // -------------------------------------------------------------
            // 窗口组装寄存：头部弹出（窗口发射）+ 尾部追加（拍消费）
            // -------------------------------------------------------------
            if (w_beat_use && (w_rep_n != 3'd0)) begin
                for (int e = 0; e < 6; e++) begin
                    if (3'(e) < w_rep_n) begin
                        w_asm_blk[w_asm_cnt - (w_win_issue ? {1'b0, w_win_k} : 4'd0) + 4'(e)]
                            <= w_rep_blk[e];
                        w_asm_last[w_asm_cnt - (w_win_issue ? {1'b0, w_win_k} : 4'd0) + 4'(e)]
                            <= w_rep_last[e];
                        w_asm_pkt_last[w_asm_cnt - (w_win_issue ? {1'b0, w_win_k} : 4'd0) + 4'(e)]
                            <= w_rep_pkt_last[e];
                    end
                end
            end
            if (w_win_issue) begin
                for (int q = 0; q < 8; q++) begin
                    if (4'(q) < (w_asm_cnt - {1'b0, w_win_k})) begin
                        w_asm_blk[q]  <= w_asm_blk[q + int'(w_win_k)];
                        w_asm_last[q] <= w_asm_last[q + int'(w_win_k)];
                        w_asm_pkt_last[q] <= w_asm_pkt_last[q + int'(w_win_k)];
                    end
                end
            end
            w_asm_cnt <= w_asm_cnt - (w_win_issue ? {1'b0, w_win_k} : 4'd0)
                         + (w_beat_use ? {1'b0, w_rep_n} : 4'd0);

            // -------------------------------------------------------------
            // 窗口发射 → S1 输入边界寄存（右对齐装载；缺席 lane=0〔§4.2〕；
            // Y 折叠在 S1 级输入（w_r0_fold 独热），保 Y 回环恰 3 级 ⇒ II=3）
            // -------------------------------------------------------------
            if (w_win_issue) begin
                for (int m = 0; m < 4; m++) begin
                    if (3'(m) >= (3'd4 - w_win_k))
                        w_r0_blk[m] <= w_asm_blk[m - (4 - int'(w_win_k))];
                    else
                        w_r0_blk[m] <= '0;
                end
                w_r0_fold  <= 4'b0001 << (3'd4 - w_win_k);
                w_r0_sid   <= w_pkt_sid_r;
                // 〔BUG-M5-C 修复〕末窗标记=窗内含包末块（w_asm_pkt_last）；
                // 原式取段尾标记（w_asm_last）→Tag 在首个段尾窗被错窗提交
                w_r0_last  <= w_asm_pkt_last[{1'b0, w_win_k} - 4'd1];
                w_r0_valid <= 1'b1;
            end
            else begin
                w_r0_valid <= 1'b0;
            end

            // -------------------------------------------------------------
            // 流级窗口发射间隔（D-15）：发射流置 2、各流独立递减 ⇒ 同流 II=3、
            // 跨流不互锁（stride-3 轮转可 1 窗/拍）；w_gap 为当前流组合镜像
            // -------------------------------------------------------------
            for (int s = 0; s < STREAM_NUM; s++) begin
                if (w_win_issue && (SID_W'(s) == w_pkt_sid_r))
                    w_win_gap[s] <= 2'd2;
                else if (w_win_gap[s] != 2'd0)
                    w_win_gap[s] <= w_win_gap[s] - 2'd1;
            end

            // -------------------------------------------------------------
            // S1 → S2 → S3 逐级寄存（3 级流水，P1 链切断不合并〔§4.3〕）
            // -------------------------------------------------------------
            w_s1_valid <= w_r0_valid;
            w_s1_sid   <= w_r0_sid;
            w_s1_last  <= w_r0_last;
            for (int m = 0; m < 4; m++) begin
                w_s1_pp_lo[m] <= w_s1_pp_lo_next[m];
                w_s1_pp_hi[m] <= w_s1_pp_hi_next[m];
            end

            w_s2_valid <= w_s1_valid;
            w_s2_sid   <= w_s1_sid;
            w_s2_last  <= w_s1_last;
            for (int m = 0; m < 4; m++) begin
                w_s2_red[m] <= w_s2_red_next[m];
            end

            if (w_s2_valid) begin
                w_y_acc <= w_s3_sum;   // S3 累加：y' = ⊕ 4 路窗口结果（Y 已折叠进首有效 lane）
            end
            o_y_acc <= w_y_acc;
        end
    end

endmodule : ghash_core
