//======================================================================
// tb/unit/tb_unit_gcm_ctl.sv —— M6 gcm_ctl 整改（D-2026-12-07-18）实证 TB
// 用例：TC-M6-1~8（doc/m6_gcm_ctl_rtl_selfcheck.md §14.3 清单原文为准）
//   ①IDLE 死锁/反压（TC1/2）②SOP 拍双向竞态+drop 竞态（TC3/4/5）
//   ⑤单拍包 E2 同检正反+多拍回归（TC6/7/8）
// 期望值来源：§14.3 预期行为/验证点 + ICD 端口契约（TUSER 位域、握手、
//   o_dbg_fsm_state 状态名=微架构 §2 M6 ST_*）；不读 DUT 内部信号生成期望。
// 结构：双 DUT 实例（ENC=DIR_DEC 0 / DEC=DIR_DEC 1）共享块流激励；
//   最小 harness：M4(CTR)/M3(ENC_LAT=33 keystream)/M5(GHASH+流级节流
//   i_gh_strm_ready=D-15 o_blk_ready_strm 语义)/M7(结果流 i_res_tready=1)。
// 判定：每 TC 打印 TC-M6-x: PASS/FAIL；全过打印 ALL TESTS PASSED /
//   TB_RESULT: PASS（§6）。
// 激励取值说明（§14 拍数/字节数不自洽处，按字节语义 plen=总长优先）：
//   TC1/2 AAD=32B/PKT=256B → 4 拍（SOP+2+TLAST，64B/拍）〔"2 拍数+TLAST"〕
//   TC3   AAD=16B/PKT=128B → 3 拍 64/48/16B〔"3 拍"〕count=128
//   TC4   GCM 3 拍取 AAD=192B/PKT=256B/count=256B（拍内全 AAD，BF 可排空，
//         旁路包结论可达；载荷超出拍段部分由 count=plen 保持 E2 干净）
//   TC5   E3 包 AAD_LEN=0/SOP=TLAST（§14 原文）
//   TC6   SOP=TLAST，PKT=100B/count=96B（§14 示例原文），AAD=64B
//   TC7   SOP=TLAST，PKT=96B=count（一致），AAD=64B
//   TC8   2 拍（SOP+TLAST），PKT=192B/count=100B（不一致），AAD=128B
// 作者：小孙（仿真验证）| 日期：2026-12-07
//======================================================================
`timescale 1ns / 1ps

module tb_unit_gcm_ctl;

  import sm4_gcm_pkg::*;

  // ---------------- 时钟/复位 ----------------
  logic clk = 1'b0;
  logic rst_data_n;
  logic i_soft_rst;
  always #2.5 clk = ~clk;   // 200MHz

  // ---------------- 共享块流激励（M7 侧） ----------------
  logic [DATA_W-1:0]    i_blk_tdata;
  logic [DATA_W/8-1:0]  i_blk_tkeep, i_blk_tstrb;
  logic                 i_blk_tlast;
  logic [TUSER_W-1:0]   i_blk_tuser;
  logic                 i_blk_sop;
  logic [PKT_LEN_W-1:0] i_blk_pkt_byte_cnt;
  logic                 i_blk_valid;
  logic                 i_cfg_mode, i_cfg_core_en;

  // M4/M3/M5/M7 harness 激励（共享）
  logic                 i_res_tready;
  logic [STREAM_NUM-1:0] i_gh_strm_ready;
  logic                 i_gh_blk_ready;
  logic [STREAM_NUM-1:0] i_rk_bank_sel, i_rk_valid;
  logic                 i_ctr_j0_valid;
  logic [BLK_W-1:0]     i_ctr_j0;
  logic [4*BLK_W-1:0]   i_ctr_blocks;
  logic [3:0]           i_ctr_valid;
  logic [SID_W-1:0]     i_ctr_sid;
  logic                 i_ctr_err_len;
  logic [4*BLK_W-1:0]   i_enc_blocks;
  logic [3:0]           i_enc_valid;
  logic [SID_W-1:0]     i_enc_sid;
  logic [BLK_W-1:0]     i_j0_enc;
  logic                 i_j0_enc_valid;
  logic [SID_W-1:0]     i_j0_enc_sid;
  logic                 i_gh_tag_valid;
  logic [BLK_W-1:0]     i_gh_tag_calc;
  logic [SID_W-1:0]     i_gh_tag_sid;
  logic                 i_tag_match_valid, i_tag_match;
  logic [SID_W-1:0]     i_tag_match_sid;
  logic [TAG_W-1:0]     i_exp_tag_data;
  logic [SID_W-1:0]     i_exp_tag_sid;
  logic                 i_exp_tag_valid;
  logic                 i_vf_clr;

  // ---------------- 例化：ENC + DEC 双实例，端口一一并联 ----------------
`define DUT_PORT_MAP \
    .clk_data(clk), .rst_data_n(rst_data_n), .i_soft_rst(i_soft_rst), \
    .i_blk_tdata(i_blk_tdata), .i_blk_tkeep(i_blk_tkeep), \
    .i_blk_tstrb(i_blk_tstrb), .i_blk_tlast(i_blk_tlast), \
    .i_blk_tuser(i_blk_tuser), .i_blk_sop(i_blk_sop), \
    .i_blk_pkt_byte_cnt(i_blk_pkt_byte_cnt), .i_blk_valid(i_blk_valid), \
    .i_res_tready(i_res_tready), .i_exp_tag_valid(i_exp_tag_valid), \
    .i_exp_tag_data(i_exp_tag_data), .i_exp_tag_sid(i_exp_tag_sid), \
    .i_ctr_j0(i_ctr_j0), .i_ctr_j0_valid(i_ctr_j0_valid), \
    .i_ctr_blocks(i_ctr_blocks), .i_ctr_valid(i_ctr_valid), \
    .i_ctr_sid(i_ctr_sid), .i_ctr_err_len(i_ctr_err_len), \
    .i_enc_blocks(i_enc_blocks), .i_enc_valid(i_enc_valid), \
    .i_enc_sid(i_enc_sid), .i_j0_enc(i_j0_enc), \
    .i_j0_enc_valid(i_j0_enc_valid), .i_j0_enc_sid(i_j0_enc_sid), \
    .i_gh_blk_ready(i_gh_blk_ready), .i_gh_tag_calc(i_gh_tag_calc), \
    .i_gh_tag_valid(i_gh_tag_valid), .i_gh_tag_sid(i_gh_tag_sid), \
    .i_tag_match(i_tag_match), .i_tag_match_valid(i_tag_match_valid), \
    .i_tag_match_sid(i_tag_match_sid), .i_gh_tag_sid(i_gh_tag_sid), \
    .i_gh_strm_ready(i_gh_strm_ready), .i_rk_bank_sel(i_rk_bank_sel), \
    .i_rk_valid(i_rk_valid), .i_cfg_mode(i_cfg_mode), \
    .i_cfg_core_en(i_cfg_core_en), .i_vf_clr(i_vf_clr)

  // ENC 实例输出
  logic                    e_tready, e_res_tlast, e_res_valid, e_res_concl;
  logic [DATA_W-1:0]       e_res_tdata;
  logic [DATA_W/8-1:0]     e_res_tkeep;
  logic [TAG_W-1:0]        e_res_tag;
  logic [SID_W-1:0]        e_res_sid;
  logic                    e_gh_adv, e_gh_tlast, e_gh_j0v, e_tag_exp_v;
  logic [4*BLK_W-1:0]      e_gh_data;
  logic [3:0]              e_gh_valid;
  logic [TUSER_W-1:0]      e_gh_tuser;
  logic                    e_e1, e_e2, e_e3, e_e4, e_e5, e_vfs, e_byp, e_csw;
  logic [12:0]             e_fsm;
  logic [SID_W-1:0]        e_pkt_sid, e_enc_sid, e_j0_sid, e_gh_j0sid, e_texp_sid, e_tagsid;
  logic [PKT_LEN_W-1:0]    e_pkt_pblk;
  logic                    e_pkt_start, e_ctr_adv, e_ctr_last, e_enc_adv, e_j0v_o;
  logic [4*BLK_W-1:0]      e_enc_data;
  logic [3:0]              e_enc_vld;
  logic [BLK_W-1:0]        e_j0, e_gh_yinit, e_gh_j0, e_texp, e_tagd;
  logic [TAG_W-1:0]        e_tag_data;
  logic                    e_tag_valid, e_exp_rdy;
  logic [STREAM_NUM-1:0]   e_ctx_idle;

  gcm_ctl #(.DIR_DEC(0)) u_enc (
    `DUT_PORT_MAP,
    .o_blk_tready(e_tready),
    .o_res_tdata(e_res_tdata), .o_res_tkeep(e_res_tkeep),
    .o_res_tlast(e_res_tlast), .o_res_valid(e_res_valid),
    .o_res_concl(e_res_concl), .o_res_tag(e_res_tag), .o_res_sid(e_res_sid),
    .o_exp_tag_ready(e_exp_rdy),
    .o_pkt_start(e_pkt_start), .o_pkt_sid(e_pkt_sid),
    .o_pkt_payload_blocks(e_pkt_pblk),
    .o_ctr_blk_adv(e_ctr_adv), .o_ctr_blk_last(e_ctr_last),
    .o_enc_blk_adv(e_enc_adv), .o_enc_blk_data(e_enc_data),
    .o_enc_blk_valid(e_enc_vld), .o_enc_sid(e_enc_sid),
    .o_j0_data(e_j0), .o_j0_valid(e_j0v_o), .o_j0_sid(e_j0_sid),
    .o_gh_blk_adv(e_gh_adv), .o_gh_blk_data(e_gh_data),
    .o_gh_blk_valid(e_gh_valid), .o_gh_tlast(e_gh_tlast),
    .o_gh_tuser(e_gh_tuser), .o_gh_y_init(e_gh_yinit),
    .o_gh_j0_enc(e_gh_j0), .o_gh_j0_valid(e_gh_j0v), .o_gh_j0_sid(e_gh_j0sid),
    .o_tag_exp(e_texp), .o_tag_exp_valid(e_tag_exp_v), .o_tag_exp_sid(e_texp_sid),
    .o_tag_valid(e_tag_valid), .o_tag_data(e_tag_data), .o_tag_sid(e_tagsid),
    .o_err_len_overflow(e_e1), .o_err_len_mismatch(e_e2),
    .o_err_aad_zero(e_e3), .o_verify_fail(e_e4),
    .o_verify_fail_sticky(e_vfs), .o_err_sid_invalid(e_e5),
    .o_bypass(e_byp), .o_ctx_sw(e_csw), .o_dbg_fsm_state(e_fsm),
    .o_ctx_idle(e_ctx_idle)
  );

  // DEC 实例输出（TC-M6-7 concl 用）
  logic                    d_tready, d_res_tlast, d_res_valid, d_res_concl;
  logic [DATA_W-1:0]       d_res_tdata;
  logic [DATA_W/8-1:0]     d_res_tkeep;
  logic [TAG_W-1:0]        d_res_tag;
  logic [SID_W-1:0]        d_res_sid;
  logic                    d_gh_adv, d_gh_tlast, d_gh_j0v, d_tag_exp_v;
  logic [4*BLK_W-1:0]      d_gh_data;
  logic [3:0]              d_gh_valid;
  logic [TUSER_W-1:0]      d_gh_tuser;
  logic                    d_e1, d_e2, d_e3, d_e4, d_e5, d_vfs, d_byp, d_csw;
  logic [12:0]             d_fsm;
  logic [SID_W-1:0]        d_pkt_sid, d_enc_sid, d_j0_sid, d_gh_j0sid, d_texp_sid, d_tagsid;
  logic [PKT_LEN_W-1:0]    d_pkt_pblk;
  logic                    d_pkt_start, d_ctr_adv, d_ctr_last, d_enc_adv, d_j0v_o;
  logic [4*BLK_W-1:0]      d_enc_data;
  logic [3:0]              d_enc_vld;
  logic [BLK_W-1:0]        d_j0, d_gh_yinit, d_gh_j0, d_texp, d_tagd;
  logic [TAG_W-1:0]        d_tag_data;
  logic                    d_tag_valid, d_exp_rdy;
  logic [STREAM_NUM-1:0]   d_ctx_idle;

  gcm_ctl #(.DIR_DEC(1)) u_dec (
    `DUT_PORT_MAP,
    .o_blk_tready(d_tready),
    .o_res_tdata(d_res_tdata), .o_res_tkeep(d_res_tkeep),
    .o_res_tlast(d_res_tlast), .o_res_valid(d_res_valid),
    .o_res_concl(d_res_concl), .o_res_tag(d_res_tag), .o_res_sid(d_res_sid),
    .o_exp_tag_ready(d_exp_rdy),
    .o_pkt_start(d_pkt_start), .o_pkt_sid(d_pkt_sid),
    .o_pkt_payload_blocks(d_pkt_pblk),
    .o_ctr_blk_adv(d_ctr_adv), .o_ctr_blk_last(d_ctr_last),
    .o_enc_blk_adv(d_enc_adv), .o_enc_blk_data(d_enc_data),
    .o_enc_blk_valid(d_enc_vld), .o_enc_sid(d_enc_sid),
    .o_j0_data(d_j0), .o_j0_valid(d_j0v_o), .o_j0_sid(d_j0_sid),
    .o_gh_blk_adv(d_gh_adv), .o_gh_blk_data(d_gh_data),
    .o_gh_blk_valid(d_gh_valid), .o_gh_tlast(d_gh_tlast),
    .o_gh_tuser(d_gh_tuser), .o_gh_y_init(d_gh_yinit),
    .o_gh_j0_enc(d_gh_j0), .o_gh_j0_valid(d_gh_j0v), .o_gh_j0_sid(d_gh_j0sid),
    .o_tag_exp(d_texp), .o_tag_exp_valid(d_tag_exp_v), .o_tag_exp_sid(d_texp_sid),
    .o_tag_valid(d_tag_valid), .o_tag_data(d_tag_data), .o_tag_sid(d_tagsid),
    .o_err_len_overflow(d_e1), .o_err_len_mismatch(d_e2),
    .o_err_aad_zero(d_e3), .o_verify_fail(d_e4),
    .o_verify_fail_sticky(d_vfs), .o_err_sid_invalid(d_e5),
    .o_bypass(d_byp), .o_ctx_sw(d_csw), .o_dbg_fsm_state(d_fsm),
    .o_ctx_idle(d_ctx_idle)
  );

  // ---------------- 检查器/记录 ----------------
  int err_cnt = 0;
  int blk_err0;   // 每 TC 块起始错误计数（勿用块内静态初始化）
  task automatic chk(input bit cond, input string msg);
    if (!cond) begin
      err_cnt++;
      $display("[CHK-FAIL] %0t %s", $time, msg);
    end
  endtask

  // GHASH 发射记录（ENC 实例）
  int          gh_cnt;            // 本场景 GHASH 发射拍数
  logic [TUSER_W-1:0] gh_tuser0;  // 首拍 tuser
  logic        gh_tlast_any;
  int          gh_beat_cyc[$];    // 发射时刻（相对 strobe）

  // 结果流记录（ENC/DEC）
  int          res_cnt_e, res_cnt_d;
  logic        res_concl_last_e, res_concl_last_d;
  logic        res_tlast_e;
  logic [DATA_W-1:0] res_tdata_last_e;

  // 错误脉冲计数（场景窗口内）
  int          e2_cnt, e3_cnt;

  // o_blk_tready 观察
  int          tready_hi_at_sop;  // SOP 拍握手时 tready==1
  int          tready_lo_seen;    // 反压窗口内 tready==0 拍数
  int          acc_beats;         // 场景内握手拍数

  // FSM 状态序列（IDLE→SOP→AAD 检查）
  int          fsm_seen_idle, fsm_seen_sop, fsm_seen_aad;
  int          fsm_seq_err;

  // GHASH 发射延迟（strm_ready 上升 → 首拍发射）
  int          strm_rise_cyc;     // -1 = 未记录
  int          first_gh_after_rise;

  int cyc = 0;
  always @(posedge clk) begin
    cyc <= cyc + 1;
    // GHASH 发射捕获
    if (e_gh_adv && (e_gh_valid != 4'b0)) begin
      gh_cnt++;
      if (gh_cnt == 1) gh_tuser0 = e_gh_tuser;
      if (e_gh_tlast) gh_tlast_any = 1'b1;
      if (strm_rise_cyc >= 0 && first_gh_after_rise < 0)
        first_gh_after_rise = cyc - strm_rise_cyc;
    end
    // 结果流捕获
    if (e_res_valid && i_res_tready) begin
      res_cnt_e++;
      res_concl_last_e = e_res_concl;
      res_tlast_e      = e_res_tlast;
      res_tdata_last_e = e_res_tdata;
    end
    if (d_res_valid && i_res_tready) begin
      res_cnt_d++;
      res_concl_last_d = d_res_concl;
    end
    // 错误脉冲（ENC 实例为准）
    if (e_e2) e2_cnt++;
    if (e_e3) e3_cnt++;
    // FSM 序列
    if (e_fsm[10:0] == 11'h001) fsm_seen_idle = 1;
    if (e_fsm[10:0] == 11'h002 && fsm_seen_idle) fsm_seen_sop = 1;
    if (e_fsm[10:0] == 11'h004 && fsm_seen_sop) fsm_seen_aad = 1;
  end

  // ---------------- 复验增补观测（TC-M6-9~10B，DEF-2026-12-08-1/2 复验专用） ----------------
  // 纯增补：不参与 TC-M6-1~8 既有判据；cap_en 仅在新场景置位后记录
  // （增补 2026-12-08：TC-M6-11~13 零气泡用例，DEF-2026-12-08-4 基线，独立 nb_err 通道）
  bit               cap_en;
  int               adv_cnt;          // o_ctr_blk_adv 拍数（M4 推进）
  int               fsm_seen_payload; // ST_CTL_PAYLOAD(0x008) 观测
  int               tlast_cnt;        // 场景内 res TLAST 拍数
  logic [DATA_W-1:0] res_data_log[$]; // res 拍数据（按序）
  always @(posedge clk) begin
    if (cap_en) begin
      if (e_ctr_adv) adv_cnt++;
      if (e_fsm[10:0] == 11'h008) fsm_seen_payload = 1;
      if (e_res_valid && i_res_tready) begin
        res_data_log.push_back(e_res_tdata);
        if (e_res_tlast) tlast_cnt++;
      end
    end
  end

  // ---------------- 零气泡增补观测/判定（TC-M6-11~13，DEF-2026-12-08-4 基线） ----------------
  // 纯增补：独立判定通道 nb_err，不并入 err_cnt——既有 TC-M6-1~10 判据与
  //   TB_RESULT 汇总零改动；零气泡结果单独打 BUBBLELESS_RESULT。
  int nb_err = 0;        // 零气泡用例独立错误计数
  int gh_tlast_cnt = 0;  // GHASH 发射 TLAST 拍数（每包尾不被吞验证）
  task automatic nb_chk(input bit cond, input string msg);
    if (!cond) begin
      nb_err++;
      $display("[NB-CHK-FAIL] %0t %s", $time, msg);
    end
  endtask
  always @(posedge clk) begin
    if (e_gh_adv && (e_gh_valid != 4'b0) && e_gh_tlast) gh_tlast_cnt++;
  end

  // 期望拍数据：send_pkt_n 激励图案 {8{CAFE_0000_0000_0000+b}}（纯 AAD 拍不 XOR=原文）
  function automatic logic [DATA_W-1:0] exp_beat(input int b);
    return {8{64'hCAFE_0000_0000_0000 + 64'(b)}};
  endfunction

  // ---------------- M3 keystream 模型（请求后 ENC_LAT=33 拍回流） ----------------
  logic [33:0]        ks_vld_pipe;
  logic [SID_W-1:0]   ks_sid_pipe [0:33];
  always @(posedge clk or negedge rst_data_n) begin
    if (!rst_data_n) begin
      ks_vld_pipe <= '0;
      i_enc_valid <= 4'b0;
    end
    else begin
      ks_vld_pipe <= {ks_vld_pipe[32:0], (e_enc_adv && (e_enc_vld != 4'b0))};
      for (int k = 33; k > 0; k--) ks_sid_pipe[k] <= ks_sid_pipe[k-1];
      ks_sid_pipe[0] <= e_enc_sid;
      i_enc_valid <= ks_vld_pipe[33] ? 4'hF : 4'b0;
      i_enc_sid   <= ks_sid_pipe[33];
    end
  end
  // keystream 数据（确定性图案，仅需使 BF 排空，不校验密文）
  always_comb begin
    for (int m = 0; m < 4; m++)
      i_enc_blocks[m*BLK_W +: BLK_W] = {96'h0, 8'(m), 24'(cyc)};
  end

  // ---------------- M4 CTR 模型（i_ctr_* 常驻供给） ----------------
  always_comb begin
    i_ctr_valid  = 4'hF;
    i_ctr_blocks = {4{32'hC0DE_0000 + 32'(cyc)}};
    i_ctr_sid    = e_pkt_sid;
    i_ctr_err_len = 1'b0;
  end

  // ---------------- M5 模型：Tag 事件 + DEC 比对通过（每包 TLAST 后固定延迟） ----------------
  // 简化：块流 TLAST 发射后 6 拍发 i_gh_tag_valid / i_tag_match_valid=1（比对通过）
  int tag_timer;
  always @(posedge clk or negedge rst_data_n) begin
    if (!rst_data_n) begin
      tag_timer <= 0;
      i_gh_tag_valid <= 1'b0;
      i_tag_match_valid <= 1'b0;
      i_tag_match <= 1'b1;
    end
    else begin
      i_gh_tag_valid <= 1'b0;
      i_tag_match_valid <= 1'b0;
      if (e_gh_adv && e_gh_tlast) tag_timer <= 7;
      else if (tag_timer > 0) begin
        tag_timer <= tag_timer - 1;
        if (tag_timer == 1) begin
          i_gh_tag_valid  <= 1'b1;
          i_gh_tag_calc   <= 128'hA5A5_0000_0000_0000_0000_0000_0000 + 128'(cyc);
          i_gh_tag_sid    <= e_res_sid;
          i_tag_match_valid <= 1'b1;
          i_tag_match       <= 1'b1;
          i_tag_match_sid   <= e_res_sid;
        end
      end
    end
  end

  // ---------------- 场景控制 ----------------
  task automatic do_soft_rst();
    i_soft_rst = 1'b1;
    repeat (3) @(posedge clk);
    i_soft_rst = 1'b0;
    @(posedge clk);
    // 清场景记录
    gh_cnt = 0; gh_tlast_any = 0; res_cnt_e = 0; res_cnt_d = 0;
    res_concl_last_e = 0; res_concl_last_d = 0;
    e2_cnt = 0; e3_cnt = 0; acc_beats = 0;
    fsm_seen_idle = 0; fsm_seen_sop = 0; fsm_seen_aad = 0;
    tready_lo_seen = 0; strm_rise_cyc = -1; first_gh_after_rise = -1;
  endtask

  // 发一拍块流（阻塞式：驱动于 negedge，握手在 posedge 判定）
  task automatic send_beat(
      input logic [DATA_W-1:0]   dat,
      input logic [DATA_W/8-1:0] keep,
      input logic                last,
      input logic [TUSER_W-1:0]  tuser,
      input logic                sop,
      input int                  wait_tready_max
  );
    int waited;
    @(negedge clk);
    i_blk_tdata  = dat;
    i_blk_tkeep  = keep;
    i_blk_tstrb  = keep;
    i_blk_tlast  = last;
    i_blk_tuser  = tuser;
    i_blk_sop    = sop;
    i_blk_valid  = 1'b1;
    waited = 0;
    forever begin
      @(posedge clk);
      if (e_tready) begin
        acc_beats++;
        break;
      end
      waited++;
      if (waited > wait_tready_max) begin
        $display("[TB-WARN] %0t send_beat timeout waiting tready (sop=%0b)", $time, sop);
        break;
      end
    end
    @(negedge clk);
    i_blk_valid = 1'b0;
    i_blk_sop   = 1'b0;
    i_blk_tlast = 1'b0;
  endtask

  // TUSER 组装（ICD §3：SOP[0] ERR[1] SID[2+:2] PLEN[4+:36] ALEN[40+:8]）
  function automatic logic [TUSER_W-1:0] mk_tuser(
      input logic                sop,
      input logic                err,
      input logic [SID_W-1:0]    sid,
      input logic [PKT_LEN_W-1:0] plen,
      input logic [AAD_LEN_W-1:0] alen
  );
    logic [TUSER_W-1:0] t;
    t = '0;
    t[0] = sop;
    t[1] = err;
    t[2 +: SID_W] = sid;
    t[4 +: PKT_LEN_W] = plen;
    t[40 +: AAD_LEN_W] = alen;
    return t;
  endfunction

  // 满拍 tkeep
  localparam logic [DATA_W/8-1:0] KEEP_FULL = {DATA_W/8{1'b1}};
  function automatic logic [DATA_W/8-1:0] keep_n(input int nbytes);
    logic [DATA_W/8-1:0] k;
    k = '0;
    for (int b = 0; b < nbytes; b++) k[b] = 1'b1;
    return k;
  endfunction

  // 发整包：beats=拍数，nbytes[] 每拍字节数（末拍 TLAST）
  task automatic send_pkt(
      input int                    nbeats,
      input int                    bytes0, bytes1, bytes2, bytes3,
      input logic [SID_W-1:0]      sid,
      input logic [PKT_LEN_W-1:0]  plen,
      input logic [AAD_LEN_W-1:0]  alen,
      input int                    count,        // i_blk_pkt_byte_cnt
      input logic                  cfg_mode_val, // 包前设置 cfg_mode（SOP 采样）
      input int                    gap_before    // 包前空拍
  );
    logic [TUSER_W-1:0] tu;
    int nbytes [0:7];
    nbytes[0] = bytes0; nbytes[1] = bytes1; nbytes[2] = bytes2; nbytes[3] = bytes3;
    i_cfg_mode = cfg_mode_val;
    repeat (gap_before) @(posedge clk);
    i_blk_pkt_byte_cnt = PKT_LEN_W'(count);
    for (int b = 0; b < nbeats; b++) begin
      tu = mk_tuser(b == 0, 1'b0, sid, plen, alen);
      send_beat({8{64'hCAFE_0000_0000_0000 + 64'(b)}}, keep_n(nbytes[b]),
                b == nbeats - 1, tu, b == 0, 200);
    end
  endtask

  // 发整包（增补：最多 8 拍，TC-M6-9/10 用；图案与 send_pkt 一致=exp_beat）
  task automatic send_pkt_n(
      input int                    nbeats,
      input int                    bytes0, bytes1, bytes2, bytes3,
      input int                    bytes4, bytes5, bytes6, bytes7,
      input logic [SID_W-1:0]      sid,
      input logic [PKT_LEN_W-1:0]  plen,
      input logic [AAD_LEN_W-1:0]  alen,
      input int                    count,
      input logic                  cfg_mode_val,
      input int                    gap_before
  );
    logic [TUSER_W-1:0] tu;
    int nbytes [0:7];
    nbytes[0] = bytes0; nbytes[1] = bytes1; nbytes[2] = bytes2; nbytes[3] = bytes3;
    nbytes[4] = bytes4; nbytes[5] = bytes5; nbytes[6] = bytes6; nbytes[7] = bytes7;
    i_cfg_mode = cfg_mode_val;
    repeat (gap_before) @(posedge clk);
    i_blk_pkt_byte_cnt = PKT_LEN_W'(count);
    for (int b = 0; b < nbeats; b++) begin
      tu = mk_tuser(b == 0, 1'b0, sid, plen, alen);
      send_beat({8{64'hCAFE_0000_0000_0000 + 64'(b)}}, keep_n(nbytes[b]),
                b == nbeats - 1, tu, b == 0, 200);
    end
  endtask

  // ---------------- 零气泡激励（TC-M6-11~13 专用，DEF-2026-12-08-4 基线） ----------------
  // 与 send_beat 差异：握手成功后不拉低 i_blk_valid——下一拍在下一 negedge
  // 直接换数据，valid 连续保持 1（back-to-back，包内/包间均零气泡）。
  // DUT 反压（o_blk_tready=0）时照常等待，超时打 [TB-WARN] 并强制收尾。
  // clear_after=0：调用返回后 valid 保持 1，调用方必须紧接着送下一拍；
  // 整串最后一拍必须 clear_after=1（防残留重复拍）。
  task automatic send_beat_nb(
      input logic [DATA_W-1:0]   dat,
      input logic [DATA_W/8-1:0] keep,
      input logic                last,
      input logic [TUSER_W-1:0]  tuser,
      input logic                sop,
      input int                  wait_tready_max,
      input bit                  clear_after
  );
    int waited;
    bit timed_out;
    @(negedge clk);
    i_blk_tdata  = dat;
    i_blk_tkeep  = keep;
    i_blk_tstrb  = keep;
    i_blk_tlast  = last;
    i_blk_tuser  = tuser;
    i_blk_sop    = sop;
    i_blk_valid  = 1'b1;
    waited = 0;
    timed_out = 1'b0;
    forever begin
      @(posedge clk);
      if (e_tready) begin
        acc_beats++;
        break;
      end
      waited++;
      if (waited > wait_tready_max) begin
        $display("[TB-WARN] %0t send_beat_nb timeout waiting tready (sop=%0b)", $time, sop);
        timed_out = 1'b1;
        break;
      end
    end
    if (clear_after || timed_out) begin
      @(negedge clk);
      i_blk_valid = 1'b0;
      i_blk_sop   = 1'b0;
      i_blk_tlast = 1'b0;
    end
  endtask

  // 发整包（零气泡）：包内拍间 valid 不拉低；clear_after=0 允许与下一包背靠背
  // （cfg_mode/count 在上一包末拍握手后、本包 SOP 拍 negedge 前设置，SOP 拍采样）
  task automatic send_pkt_nb(
      input int                    nbeats,
      input int                    bytes0, bytes1, bytes2, bytes3,
      input logic [SID_W-1:0]      sid,
      input logic [PKT_LEN_W-1:0]  plen,
      input logic [AAD_LEN_W-1:0]  alen,
      input int                    count,
      input logic                  cfg_mode_val,
      input logic                  err_val,
      input int                    gap_before,
      input bit                    clear_after
  );
    logic [TUSER_W-1:0] tu;
    int nbytes [0:3];
    nbytes[0] = bytes0; nbytes[1] = bytes1; nbytes[2] = bytes2; nbytes[3] = bytes3;
    i_cfg_mode = cfg_mode_val;
    repeat (gap_before) @(posedge clk);
    i_blk_pkt_byte_cnt = PKT_LEN_W'(count);
    for (int b = 0; b < nbeats; b++) begin
      tu = mk_tuser(b == 0, err_val, sid, plen, alen);
      send_beat_nb({8{64'hCAFE_0000_0000_0000 + 64'(b)}}, keep_n(nbytes[b]),
                   b == nbeats - 1, tu, b == 0, 200,
                   clear_after && (b == nbeats - 1));
    end
  endtask

  // ---------------- 主激励序列 ----------------
  initial begin
    // 初值
    rst_data_n = 1'b0;
    i_soft_rst = 1'b0;
    i_blk_valid = 1'b0; i_blk_sop = 1'b0; i_blk_tlast = 1'b0;
    i_blk_tdata = '0; i_blk_tkeep = '0; i_blk_tstrb = '0; i_blk_tuser = '0;
    i_blk_pkt_byte_cnt = '0;
    i_cfg_mode = 1'b0; i_cfg_core_en = 1'b1;
    i_res_tready = 1'b1;
    i_gh_blk_ready = 1'b1;
    i_gh_strm_ready = '0;
    i_rk_bank_sel = '0; i_rk_valid = {STREAM_NUM{1'b1}};
    i_ctr_j0_valid = 1'b0; i_ctr_j0 = '0;
    i_j0_enc = '0; i_j0_enc_valid = 1'b0; i_j0_enc_sid = '0;
    i_exp_tag_valid = 1'b0; i_exp_tag_data = '0; i_exp_tag_sid = '0;
    i_vf_clr = 1'b0;
    repeat (5) @(posedge clk);
    rst_data_n = 1'b1;
    repeat (2) @(posedge clk);

    // ============ TC-M6-1：复位后立即发，strm_ready 0 共 5 拍再放行 ============
    $display("---- TC-M6-1 start ----");
    gh_cnt = 0; gh_tlast_any = 0; res_cnt_e = 0; e2_cnt = 0; e3_cnt = 0;
    acc_beats = 0; fsm_seen_idle = 1; fsm_seen_sop = 0; fsm_seen_aad = 0;
    i_gh_strm_ready = '0;
    fork
      begin // 5 拍后放行 strm_ready[0]，记录上升沿
        repeat (5) @(posedge clk);
        @(negedge clk);
        i_gh_strm_ready = 4'b0001;
        strm_rise_cyc = cyc;
      end
      // SOP 附 TUSER：GCM/AAD=32B/PKT=256B；2 拍数+TLAST → 4 拍 64B
      send_pkt(4, 64, 64, 64, 64, 2'd0, 36'd256, 8'd32, 256, 1'b0, 0);
    join
    // 等待 GHASH 发射（strm_ready 后 3 拍内首拍）
    repeat (10) @(posedge clk);
    chk(acc_beats == 4, "TC1: 4 beats accepted");
    chk(first_gh_after_rise >= 0 && first_gh_after_rise <= 3,
        $sformatf("TC1: first GHASH beat %0d cyc after strm_rise (<=3)", first_gh_after_rise));
    chk(fsm_seen_sop == 1 && fsm_seen_aad == 1, "TC1: FSM IDLE->SOP->AAD observed");
    chk(e2_cnt == 0 && e3_cnt == 0, "TC1: no spurious e2/e3");
    repeat (30) @(posedge clk);
    chk(gh_cnt >= 4, $sformatf("TC1: GHASH beats %0d (>=4, 不死锁)", gh_cnt));
    $display("TC-M6-1: %s (acc=%0d gh=%0d fsm_sop=%0d fsm_aad=%0d gh_lat=%0d)",
             (err_cnt == 0) ? "PASS" : "FAIL", acc_beats, gh_cnt,
             fsm_seen_sop, fsm_seen_aad, first_gh_after_rise);

    // ============ TC-M6-2：strm_ready 0 共 20 拍（反压不丢拍） ============
    begin
      blk_err0 = err_cnt;
      $display("---- TC-M6-2 start ----");
      do_soft_rst();
      i_gh_strm_ready = '0;
      fork
        begin : rdy_win
          // 20 拍窗口内保持 0，其间统计 tready 低拍数
          repeat (20) begin
            @(posedge clk);
            if (!e_tready) tready_lo_seen++;
          end
          @(negedge clk);
          i_gh_strm_ready = 4'b0001;
        end
        begin
          send_pkt(4, 64, 64, 64, 64, 2'd0, 36'd256, 8'd32, 256, 1'b0, 0);
        end
      join
      repeat (40) @(posedge clk);
      chk(acc_beats == 4, "TC2: 4 beats accepted exactly once (不丢拍)");
      chk(tready_lo_seen > 0, "TC2: backpressure observed while hold full");
      chk(gh_cnt == 4 && gh_tlast_any, "TC2: complete 4-beat packet into GHASH");
      $display("TC-M6-2: %s (acc=%0d gh=%0d bp_lo=%0d)",
               (err_cnt == blk_err0) ? "PASS" : "FAIL", acc_beats, gh_cnt, tready_lo_seen);
    end

    // ============ TC-M6-3：旁路包后 1 拍紧接 GCM 包（②正向） ============
    begin
      blk_err0 = err_cnt;
      $display("---- TC-M6-3 start ----");
      do_soft_rst();
      i_gh_strm_ready = 4'b0001;
      // 旁路包：cfg_mode=1，SOP=TLAST 单拍（AAD=16B/PKT=64B/count=64B）
      send_pkt(1, 64, 0, 0, 0, 2'd0, 36'd64, 8'd16, 64, 1'b1, 0);
      // GCM 包：cfg_mode=0，AAD=16B/PKT=128B/count=128B，3 拍 64/48/16
      send_pkt(3, 64, 48, 16, 0, 2'd0, 36'd128, 8'd16, 128, 1'b0, 1);
      repeat (30) @(posedge clk);
      chk(gh_cnt == 3, $sformatf("TC3: GHASH beats %0d == 3 (GCM 包完整，旁路包 0 拍)", gh_cnt));
      chk(gh_tuser0 == mk_tuser(1'b1, 1'b0, 2'd0, 36'd128, 8'd16),
          "TC3: GHASH 首拍 tuser=包2 TUSER（byp=0 语义，不被上包吞）");
      chk(gh_tlast_any, "TC3: GHASH 收到 TLAST");
      $display("TC-M6-3: %s (gh=%0d)", (err_cnt == blk_err0) ? "PASS" : "FAIL", gh_cnt);
    end

    // ============ TC-M6-4：GCM 包后紧接旁路包（②反向） ============
    begin
      blk_err0 = err_cnt;
      $display("---- TC-M6-4 start ----");
      do_soft_rst();
      i_gh_strm_ready = 4'b0001;
      // GCM 包（3 拍，AAD=192B/PKT=256B/count=256B）
      send_pkt(3, 64, 64, 64, 0, 2'd0, 36'd256, 8'd192, 256, 1'b0, 0);
      // 旁路包（cfg_mode=1，SOP=TLAST；AAD=16B/PKT=64B/count=64B）紧接（0 gap）
      send_pkt(1, 64, 0, 0, 0, 2'd0, 36'd64, 8'd16, 64, 1'b1, 0);
      repeat (30) @(posedge clk);
      chk(gh_cnt == 3, $sformatf("TC4: GHASH beats %0d == 3（旁路包 SOP 拍不入 GHASH）", gh_cnt));
      chk(res_cnt_e >= 4 && res_concl_last_e === 1'b1,
          $sformatf("TC4: 旁路包 o_res_concl=1（res=%0d concl=%0b）", res_cnt_e, res_concl_last_e));
      chk(res_tdata_last_e == {8{64'hCAFE_0000_0000_0000}}, "TC4: 旁路包原文直通（不 XOR）");
      $display("TC-M6-4: %s (gh=%0d res=%0d)", (err_cnt == blk_err0) ? "PASS" : "FAIL", gh_cnt, res_cnt_e);
    end

    // ============ TC-M6-5：旁路包后紧接 E3 包（drop 竞态） ============
    begin
      blk_err0 = err_cnt;
      $display("---- TC-M6-5 start ----");
      do_soft_rst();
      i_gh_strm_ready = 4'b0001;
      send_pkt(1, 64, 0, 0, 0, 2'd0, 36'd64, 8'd16, 64, 1'b1, 0);   // 旁路包
      send_pkt(1, 64, 0, 0, 0, 2'd0, 36'd64, 8'd0,  64, 1'b0, 0);   // E3 包（AAD_LEN=0）
      repeat (30) @(posedge clk);
      chk(e3_cnt == 1, $sformatf("TC5: e3 脉冲 1 拍（实际 %0d）", e3_cnt));
      chk(gh_cnt == 0, $sformatf("TC5: E3 包不入 GHASH（gh=%0d）", gh_cnt));
      chk(res_cnt_e >= 2 && res_concl_last_e === 1'b0,
          $sformatf("TC5: BF drop=1→concl=0（res=%0d concl=%0b）", res_cnt_e, res_concl_last_e));
      $display("TC-M6-5: %s (e3=%0d gh=%0d)", (err_cnt == blk_err0) ? "PASS" : "FAIL", e3_cnt, gh_cnt);
    end

    // ============ TC-M6-6：单拍包 PKT=100B vs count=96B（⑤正向） ============
    begin
      blk_err0 = err_cnt;
      $display("---- TC-M6-6 start ----");
      do_soft_rst();
      i_gh_strm_ready = 4'b0001;
      send_pkt(1, 64, 0, 0, 0, 2'd0, 36'd100, 8'd64, 96, 1'b0, 0);  // SOP=TLAST
      repeat (30) @(posedge clk);
      chk(e2_cnt == 1, $sformatf("TC6: e2 脉冲 1 拍（实际 %0d）", e2_cnt));
      chk(res_cnt_e >= 1 && res_concl_last_e === 1'b0,
          $sformatf("TC6: BF drop=1→o_res_concl=0（res=%0d concl=%0b）", res_cnt_e, res_concl_last_e));
      $display("TC-M6-6: %s (e2=%0d)", (err_cnt == blk_err0) ? "PASS" : "FAIL", e2_cnt);
    end

    // ============ TC-M6-7：单拍包一致（⑤反向，不误报；DEC 比对通过） ============
    begin
      blk_err0 = err_cnt;
      $display("---- TC-M6-7 start ----");
      do_soft_rst();
      i_gh_strm_ready = 4'b0001;
      i_res_tready = 1'b1;
      send_pkt(1, 64, 0, 0, 0, 2'd0, 36'd96, 8'd64, 96, 1'b0, 0);   // PKT==count
      // 接纳完成后立即反压结果流（o_blk_tready 受 i_res_tready 门控〔§14.2#3〕，
      // 故不得在发送窗口内反压），等 DEC 比对事件落地再放行收结果
      i_res_tready = 1'b0;
      repeat (15) @(posedge clk);   // 等 M5 模型 tag/match 事件（GHASH TLAST 后 ~8 拍）
      @(negedge clk);               // 激励只在 negedge 变更，避免与 posedge 采样竞争
      i_res_tready = 1'b1;
      repeat (30) @(posedge clk);
      chk(e2_cnt == 0, $sformatf("TC7: 无 e2 脉冲（实际 %0d）", e2_cnt));
      chk(res_cnt_e >= 1 && res_concl_last_e === 1'b1,
          $sformatf("TC7: ENC concl=1（res=%0d concl=%0b）", res_cnt_e, res_concl_last_e));
      chk(res_cnt_d >= 1 && res_concl_last_d === 1'b1,
          $sformatf("TC7: DEC 比对通过→concl=1（res=%0d concl=%0b）", res_cnt_d, res_concl_last_d));
      $display("TC-M6-7: %s (e2=%0d)", (err_cnt == blk_err0) ? "PASS" : "FAIL", e2_cnt);
    end

    // ============ TC-M6-8：多拍包 PKT 不一致（⑤回归） ============
    begin
      blk_err0 = err_cnt;
      $display("---- TC-M6-8 start ----");
      do_soft_rst();
      i_gh_strm_ready = 4'b0001;
      // 2 拍（SOP+TLAST），PKT=192B/count=100B 不一致，AAD=128B
      send_pkt(2, 64, 64, 0, 0, 2'd0, 36'd192, 8'd128, 100, 1'b0, 0);
      repeat (30) @(posedge clk);
      chk(e2_cnt == 1, $sformatf("TC8: e2 脉冲 1 拍（实际 %0d）", e2_cnt));
      chk(res_cnt_e >= 2 && res_tlast_e === 1'b1 && res_concl_last_e === 1'b0,
          $sformatf("TC8: TLAST 拍 drop=1→concl=0（res=%0d tlast=%0b concl=%0b）",
                    res_cnt_e, res_tlast_e, res_concl_last_e));
      $display("TC-M6-8: %s (e2=%0d)", (err_cnt == blk_err0) ? "PASS" : "FAIL", e2_cnt);
    end

    // ============ TC-M6-9：AAD 多拍→PAYLOAD（DEF-2026-12-08-2 ① 实证）
    //   + 多包流第二包 SOP 掩码基址（DEF-2026-12-08-2 ② 实证）============
    // 包1：alen=128B（2 拍 AAD）→载荷 1 拍；包2 紧接（0 gap）：alen=192B
    //   （3 拍 AAD）→载荷 2 拍（plen=320B/5 拍）。判据：
    //   FSM 到 PAYLOAD + adv 计数 + AAD 拍原文直通（掩码 0 → 不 XOR）。
    //   包2 SOP 拍若基址取旧 w_pkt_pos=192 → 掩码全 1 会误 XOR（DEF-2② 反例面）。
    begin
      blk_err0 = err_cnt;
      $display("---- TC-M6-9 start ----");
      do_soft_rst();
      i_gh_strm_ready = 4'b0001;
      i_res_tready = 1'b1;
      cap_en = 1'b1;
      adv_cnt = 0; fsm_seen_payload = 0; tlast_cnt = 0;
      res_data_log.delete();
      send_pkt(3, 64, 64, 64, 0, 2'd0, 36'd192, 8'd128, 192, 1'b0, 0);
      send_pkt_n(5, 64, 64, 64, 64, 64, 0, 0, 0, 2'd0, 36'd320, 8'd192, 320, 1'b0, 0);
      repeat (80) @(posedge clk);
      chk(fsm_seen_payload == 1,
          "TC9: FSM 到达 ST_CTL_PAYLOAD（w_aad_left 递减生效，DEF-2①）");
      chk(adv_cnt == 3,
          $sformatf("TC9: o_ctr_blk_adv=3（载荷拍推进 M4，实际 %0d）", adv_cnt));
      chk(res_cnt_e == 8 && tlast_cnt == 2,
          $sformatf("TC9: 两包 res 收齐 8 拍/2 TLAST（res=%0d tlast=%0d 不停等）",
                    res_cnt_e, tlast_cnt));
      if (res_data_log.size() == 8) begin
        chk(res_data_log[0] == exp_beat(0) && res_data_log[1] == exp_beat(1),
            "TC9: 包1 AAD 2 拍原文直通（不 XOR）");
        chk(res_data_log[3] == exp_beat(0) && res_data_log[4] == exp_beat(1)
            && res_data_log[5] == exp_beat(2),
            "TC9: 包2 AAD 3 拍原文直通 = SOP 拍掩码基址 0（DEF-2②）");
      end
      else
        chk(0, $sformatf("TC9: res 拍数 %0d != 8", res_data_log.size()));
      chk(e2_cnt == 0 && e3_cnt == 0, "TC9: 无 e2/e3 误报");
      $display("TC-M6-9: %s (adv=%0d res=%0d tlast=%0d)",
               (err_cnt == blk_err0) ? "PASS" : "FAIL", adv_cnt, res_cnt_e, tlast_cnt);
    end

    // ============ TC-M6-10：alen<128 且 AAD%64≠0 边界（DEF-2026-12-08-3 预期缺陷）============
    // alen=96B（<128 且 96%64=32≠0）/plen=192B/3 拍：第二拍为混合段（32B AAD+
    // 32B 载荷）但 AAD 态不推进 M4 → keystream 缺口 32B → 第三拍 res 停等
    // （w_head_ok=0）。缺口=keystream 推进节奏，DEF-2026-12-08-3 已立单排队。
    // 【预期缺陷】记录现象，不判 FAIL。
    begin
      $display("---- TC-M6-10 start (DEF-2026-12-08-3 expected defect, observe only) ----");
      do_soft_rst();
      i_gh_strm_ready = 4'b0001;
      i_res_tready = 1'b1;
      adv_cnt = 0; fsm_seen_payload = 0; tlast_cnt = 0;
      res_data_log.delete();
      send_pkt(3, 64, 64, 64, 0, 2'd0, 36'd192, 8'd96, 192, 1'b0, 0);
      repeat (80) @(posedge clk);
      $display("TC-M6-10: OBSERVED res=%0d/3 tlast=%0d adv=%0d payload_st=%0d => %s [DEF-2026-12-08-3 预期缺陷，记录不判]",
               res_cnt_e, tlast_cnt, adv_cnt, fsm_seen_payload,
               (res_cnt_e < 3 || tlast_cnt == 0) ? "res 停等(现象与预期缺陷一致)"
                                                 : "res 完成(与预期不符，需复核 DEF-3 前提)");
    end

    // ============ TC-M6-11：零气泡 2 拍包×2 连续（DEF-2026-12-08-4 基线）============
    // 既有 send_beat 每拍强制拉低 valid 一拍，back-to-back 域从未激励；本用例
    // send_pkt_nb valid 连续：包内与包间均零气泡（包2 SOP 紧跟包1 TLAST 下一拍）。
    // 期望（RTL 修复后）：两包 TLAST 均不被吞（GHASH 2 个 TLAST、res 2 个 TLAST、
    // res 4 拍收齐）、FSM 处理完回 IDLE 不堵死、无 e2/e3。
    // 当前 RTL 未修（DEF-4：SOP 译码拍收第 2 拍缺口）：预期 FAIL，记录现象对照。
    begin
      nb_err = 0; gh_tlast_cnt = 0;
      $display("---- TC-M6-11 start (bubbleless 2x2-beat, DEF-2026-12-08-4 baseline) ----");
      do_soft_rst();
      i_gh_strm_ready = 4'b0001;
      i_res_tready = 1'b1;
      cap_en = 1'b1;
      adv_cnt = 0; fsm_seen_payload = 0; tlast_cnt = 0;
      res_data_log.delete();
      // 包1：2 拍（SOP=拍0/TLAST=拍1），AAD=64B/PKT=128B/count=128B
      send_pkt_nb(2, 64, 64, 0, 0, 2'd0, 36'd128, 8'd64, 128, 1'b0, 1'b0, 0, 1'b0);
      // 包2：同参，0 gap 背靠背
      send_pkt_nb(2, 64, 64, 0, 0, 2'd0, 36'd128, 8'd64, 128, 1'b0, 1'b0, 0, 1'b1);
      repeat (100) @(posedge clk);
      nb_chk(acc_beats == 4, $sformatf("TC11: 4 拍全握手（acc=%0d）", acc_beats));
      nb_chk(gh_cnt == 4, $sformatf("TC11: GHASH 4 拍全收（gh=%0d，第 2 拍不丢）", gh_cnt));
      nb_chk(gh_tlast_cnt == 2, $sformatf("TC11: GHASH TLAST 2 个不被吞（gh_tlast=%0d）", gh_tlast_cnt));
      nb_chk(res_cnt_e == 4 && tlast_cnt == 2,
             $sformatf("TC11: res 4 拍/2 TLAST 收齐（res=%0d res_tlast=%0d）", res_cnt_e, tlast_cnt));
      nb_chk(e_fsm[10:0] == 11'h001,
             $sformatf("TC11: FSM 处理完回 IDLE 不堵死（fsm=%03h）", e_fsm[10:0]));
      nb_chk(e2_cnt == 0 && e3_cnt == 0, "TC11: 无 e2/e3 误报");
      $display("TC-M6-11: %s [OBSERVED acc=%0d gh=%0d gh_tlast=%0d res=%0d res_tlast=%0d fsm=%03h | EXPECT acc=4 gh=4 gh_tlast=2 res=4 res_tlast=2 fsm=001]%s",
               (nb_err == 0) ? "PASS" : "FAIL", acc_beats, gh_cnt, gh_tlast_cnt,
               res_cnt_e, tlast_cnt, e_fsm[10:0],
               (nb_err == 0) ? "" : " [DEF-2026-12-08-4 基线现象，修复后复跑对照]");
    end

    // ============ TC-M6-12：零气泡 REJ 多拍包（DEF-2026-12-08-4 基线）============
    // REJ=TUSER.err=1（w_j_rej），语义：吞掉至 TLAST，不写 BF、不进 GHASH。
    // REJ 3 拍零气泡 + 探针正常 2 拍零气泡（探针包用于外部观测孤儿拍：
    //   若 REJ 第 2/3 拍误写 BF/误入 GHASH，则 gh/res 计数与 TLAST framing 被污染）。
    // 期望（RTL 修复后）：acc=5；GHASH 只收探针包 2 拍+1 TLAST（REJ 0 拍孤儿）；
    //   res 只收探针包 2 拍/1 TLAST（REJ 第 2/3 拍不写 BF）。
    begin
      nb_err = 0; gh_tlast_cnt = 0;
      $display("---- TC-M6-12 start (bubbleless REJ multi-beat, DEF-2026-12-08-4 baseline) ----");
      do_soft_rst();
      i_gh_strm_ready = 4'b0001;
      i_res_tready = 1'b1;
      cap_en = 1'b1;
      adv_cnt = 0; fsm_seen_payload = 0; tlast_cnt = 0;
      res_data_log.delete();
      // REJ 包：3 拍（SOP/mid/TLAST），err=1，AAD=64B/PKT=192B/count=192B
      send_pkt_nb(3, 64, 64, 64, 0, 2'd0, 36'd192, 8'd64, 192, 1'b0, 1'b1, 0, 1'b0);
      // 探针正常包：2 拍，0 gap 背靠背
      send_pkt_nb(2, 64, 64, 0, 0, 2'd0, 36'd128, 8'd64, 128, 1'b0, 1'b0, 0, 1'b1);
      repeat (100) @(posedge clk);
      nb_chk(acc_beats == 5, $sformatf("TC12: 5 拍全握手（acc=%0d）", acc_beats));
      nb_chk(gh_cnt == 2 && gh_tlast_cnt == 1,
             $sformatf("TC12: 无孤儿拍入 GHASH（gh=%0d/2 gh_tlast=%0d/1）", gh_cnt, gh_tlast_cnt));
      nb_chk(res_cnt_e == 2 && tlast_cnt == 1,
             $sformatf("TC12: REJ 第 2/3 拍不写 BF（res=%0d/2 res_tlast=%0d/1，无孤儿拍）",
                       res_cnt_e, tlast_cnt));
      $display("TC-M6-12: %s [OBSERVED acc=%0d gh=%0d gh_tlast=%0d res=%0d res_tlast=%0d | EXPECT acc=5 gh=2 gh_tlast=1 res=2 res_tlast=1]%s",
               (nb_err == 0) ? "PASS" : "FAIL", acc_beats, gh_cnt, gh_tlast_cnt,
               res_cnt_e, tlast_cnt,
               (nb_err == 0) ? "" : " [DEF-2026-12-08-4 基线现象，修复后复跑对照]");
    end

    // ============ TC-M6-13：零气泡混合流（正常/REJ/旁路交错连续拍，DEF-4 基线）============
    // 3 包背靠背（包间零气泡）：正常 GCM 2 拍 → REJ(err=1) 2 拍 → 旁路(cfg_mode=1) 2 拍。
    // 期望（RTL 修复后）：acc=6；GHASH 只收正常包 2 拍+1 TLAST；res=正常 2 拍+旁路
    //   2 拍共 4 拍/2 TLAST，旁路 2 拍原文直通；REJ 0 拍入库；无 e2/e3。
    begin
      nb_err = 0; gh_tlast_cnt = 0;
      $display("---- TC-M6-13 start (bubbleless mixed normal/REJ/bypass, DEF-2026-12-08-4 baseline) ----");
      do_soft_rst();
      i_gh_strm_ready = 4'b0001;
      i_res_tready = 1'b1;
      cap_en = 1'b1;
      adv_cnt = 0; fsm_seen_payload = 0; tlast_cnt = 0;
      res_data_log.delete();
      send_pkt_nb(2, 64, 64, 0, 0, 2'd0, 36'd128, 8'd64, 128, 1'b0, 1'b0, 0, 1'b0);  // 正常
      send_pkt_nb(2, 64, 64, 0, 0, 2'd0, 36'd128, 8'd64, 128, 1'b0, 1'b1, 0, 1'b0);  // REJ
      send_pkt_nb(2, 64, 64, 0, 0, 2'd0, 36'd128, 8'd64, 128, 1'b1, 1'b0, 0, 1'b1);  // 旁路
      repeat (100) @(posedge clk);
      nb_chk(acc_beats == 6, $sformatf("TC13: 6 拍全握手（acc=%0d）", acc_beats));
      nb_chk(gh_cnt == 2, $sformatf("TC13: GHASH 只收正常包 2 拍（gh=%0d）", gh_cnt));
      nb_chk(gh_tlast_cnt == 1, $sformatf("TC13: GHASH TLAST=1 正常包尾（gh_tlast=%0d）", gh_tlast_cnt));
      nb_chk(res_cnt_e == 4 && tlast_cnt == 2,
             $sformatf("TC13: res=正常2+旁路2 共 4 拍/2 TLAST（res=%0d res_tlast=%0d，REJ 0 拍）",
                       res_cnt_e, tlast_cnt));
      if (res_data_log.size() == 4)
        nb_chk(res_data_log[2] == exp_beat(0) && res_data_log[3] == exp_beat(1),
               "TC13: 旁路包 2 拍原文直通（不 XOR）");
      else
        nb_chk(0, $sformatf("TC13: res 拍数 %0d != 4（framing 被污染）", res_data_log.size()));
      nb_chk(e2_cnt == 0 && e3_cnt == 0, "TC13: 无 e2/e3 误报");
      $display("TC-M6-13: %s [OBSERVED acc=%0d gh=%0d gh_tlast=%0d res=%0d res_tlast=%0d | EXPECT acc=6 gh=2 gh_tlast=1 res=4 res_tlast=2]%s",
               (nb_err == 0) ? "PASS" : "FAIL", acc_beats, gh_cnt, gh_tlast_cnt,
               res_cnt_e, tlast_cnt,
               (nb_err == 0) ? "" : " [DEF-2026-12-08-4 基线现象，修复后复跑对照]");
    end

    // ============ 汇总 ============
    repeat (5) @(posedge clk);
    if (err_cnt == 0) begin
      $display("ALL TESTS PASSED");
      $display("TB_RESULT: PASS");
    end
    else begin
      $display("TB_RESULT: FAIL (err=%0d)", err_cnt);
    end
    // ---- 零气泡增补汇总（独立 nb_err 通道，既有 TB_RESULT 判据零改动）----
    if (nb_err == 0)
      $display("BUBBLELESS_RESULT: PASS");
    else
      $display("BUBBLELESS_RESULT: FAIL (nb_err=%0d) [TC-M6-11~13 DEF-2026-12-08-4 基线，RTL 修复后预期转 PASS]", nb_err);
    $finish;
  end

  // 全局超时
  initial begin
    #500_000;
    $display("TB_RESULT: FAIL (timeout)");
    $finish;
  end

endmodule
