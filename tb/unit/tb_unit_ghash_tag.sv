//======================================================================
// tb/unit/tb_unit_ghash_tag.sv — M2 sm4_key_exp + M3 sm4_enc_core + M5 ghash_core
//       联合链测试平台（TC-GCM-1 Tag 路径 / KAT 向量走通 E_K(J0) 依赖链）
// 依据：PROJECT_RULES §7；doc/verification_matrix.md TC-GCM-1 判据（Tag 与期望逐字节
//       一致，不一致数=0）；doc/verification_plan_draft_v0.2.md §3；
//       rtl/ghash_core/ghash_core.sv（i_h_* = M2 o_h_* 预留口〔R-M2-3〕、
//       i_j0_* 对齐 M3 o_j0_* 插槽时序〔R-6 方案①〕、Tag=GHASH⊕E_K(J0)）；
//       tools/golden/vectors/gcm_vectors_v0.txt（TAG/H/AAD/CT/KEY/IV 期望与激励，
//       期望值唯一来源〔§7.3〕）+ expected_file_format.md §3.1
//       （J0 = IV ‖ 0^31 ‖ 1；TAG = E_K(J0) ⊕ y_last）。
// 红线（§7.3）：期望值只来自 golden 字段；采样输出端口（o_tag_calc/o_tag_match/
//       o_j0_enc/o_h_we）比对/观测，禁止读 DUT 内部信号生成期望。
// 覆盖点：
//   TC-GCM-1-TAG ：4 条 KAT 向量（GCM-D01/D03/D05/D09，sid0..3 各一流）：
//     ① M2→M5 H 供给时序（o_h_we 1 拍脉冲→M5 幂预计算→SOP 收包门控）；
//     ② M3→M5 E_K(J0) 插槽时序（J0={IV,32'd1} 注入→o_j0_* 1 拍回收→M5 按 sid 锁存）；
//     ③ Tag=GHASH⊕E_K(J0) 与 golden TAG 逐字节比对（不一致数=0）；
//     ④ DEC 比对正/反（golden TAG → o_tag_match=1；篡改 → 0）。
// PASS 标记（§6）：ALL TESTS PASSED / TB_RESULT: PASS
// 编制：小孙（仿真验证）| 日期：2026-12-07
//======================================================================
`timescale 1ns / 1ps

module tb_unit_ghash_tag;

  import tb_utils_pkg::*;
  import golden_file_pkg::*;
  import ghash_stream_pkg::*;

  localparam int STREAM_NUM = 4;
  localparam int BLK_W      = 128;
  localparam int KEY_W      = 128;
  localparam int RK_W       = 32;

  string gcm_file;
  string lock_file;

  logic clk_data;
  logic rst_data_n;

  //--------------------------------------------------------------------
  // M2 sm4_key_exp
  //--------------------------------------------------------------------
  logic [1:0]            i_key_sid;
  logic [KEY_W-1:0]      i_key_data;
  logic                  i_key_wr;
  logic                  o_key_ack;
  logic [STREAM_NUM-1:0] i_ctx_idle;
  logic                  w_rk_load_valid;
  logic [1:0]            w_rk_load_sid;
  logic                  w_rk_load_bank;
  logic [4:0]            w_rk_load_addr;
  logic [RK_W-1:0]       w_rk_load_data;
  logic                  w_rk_load_ready;
  logic [STREAM_NUM-1:0] w_rk_bank_sel;
  logic [STREAM_NUM-1:0] w_rk_valid;
  logic                  w_h_we;
  logic [BLK_W-1:0]      w_h_wdata;
  logic [1:0]            w_h_sid;

  sm4_key_exp u_key_exp (
    .clk_data        (clk_data),
    .rst_data_n      (rst_data_n),
    .i_key_sid       (i_key_sid),
    .i_key_data      (i_key_data),
    .i_key_wr        (i_key_wr),
    .o_key_ack       (o_key_ack),
    .i_ctx_idle      (i_ctx_idle),
    .o_rk_load_valid (w_rk_load_valid),
    .o_rk_load_sid   (w_rk_load_sid),
    .o_rk_load_bank  (w_rk_load_bank),
    .o_rk_load_addr  (w_rk_load_addr),
    .o_rk_load_data  (w_rk_load_data),
    .i_rk_load_ready (w_rk_load_ready),
    .o_rk_bank_sel   (w_rk_bank_sel),
    .o_rk_valid      (w_rk_valid),
    .o_h_we          (w_h_we),
    .o_h_wdata       (w_h_wdata),
    .o_h_sid         (w_h_sid)
  );

  //--------------------------------------------------------------------
  // M3 sm4_enc_core（数据通路空闲；仅 J0 插槽回收）
  //--------------------------------------------------------------------
  logic [BLK_W-1:0]      i_j0_data;
  logic                  i_j0_valid;
  logic [1:0]            i_j0_sid;
  logic [BLK_W-1:0]      w_j0_enc_m3;
  logic                  w_j0_valid_m3;
  logic [1:0]            w_j0_sid_m3;

  sm4_enc_core u_enc_core (
    .clk_data        (clk_data),
    .rst_data_n      (rst_data_n),
    .i_rk_load_valid (w_rk_load_valid),
    .i_rk_load_sid   (w_rk_load_sid),
    .i_rk_load_bank  (w_rk_load_bank),
    .i_rk_load_addr  (w_rk_load_addr),
    .i_rk_load_data  (w_rk_load_data),
    .o_rk_load_ready (w_rk_load_ready),
    .i_rk_bank_sel   (w_rk_bank_sel),
    .i_blk_adv       (1'b0),
    .i_blk_data      ('0),
    .i_blk_valid     (4'h0),
    .i_sid           (2'd0),
    .i_j0_data       (i_j0_data),
    .i_j0_valid      (i_j0_valid),
    .i_j0_sid        (i_j0_sid),
    .o_enc_blocks    (),
    .o_enc_valid     (),
    .o_blk_valid     (),
    .o_sid           (),
    .o_j0_enc        (w_j0_enc_m3),
    .o_j0_valid      (w_j0_valid_m3),
    .o_j0_sid        (w_j0_sid_m3)
  );

  //--------------------------------------------------------------------
  // M5 ghash_core（H 来自 M2、E_K(J0) 来自 M3、块流来自 TB）
  //--------------------------------------------------------------------
  logic                  i_blk_adv;
  logic [511:0]          i_blk_data;
  logic [3:0]            i_blk_valid;
  logic                  i_tlast;
  logic [47:0]           i_tuser;
  logic                  o_blk_ready;
  logic [BLK_W-1:0]      o_y_acc;
  logic [BLK_W-1:0]      o_tag_calc;
  logic                  o_tag_valid;
  logic [1:0]            o_phase;
  logic [BLK_W-1:0]      i_tag_exp;
  logic                  i_tag_exp_valid;
  logic                  o_tag_match;
  logic                  o_tag_match_valid;

  ghash_core u_ghash (
    .clk_data          (clk_data),
    .rst_data_n        (rst_data_n),
    .i_h_we            (w_h_we),
    .i_h_wdata         (w_h_wdata),
    .i_h_sid           (w_h_sid),
    .i_blk_adv         (i_blk_adv),
    .i_blk_data        (i_blk_data),
    .i_blk_valid       (i_blk_valid),
    .i_tlast           (i_tlast),
    .i_tuser           (i_tuser),
    .i_y_init          (128'd0),
    .o_blk_ready       (o_blk_ready),
    .i_j0_enc          (w_j0_enc_m3),
    .i_j0_valid        (w_j0_valid_m3),
    .i_j0_sid          (w_j0_sid_m3),
    .o_y_acc           (o_y_acc),
    .o_tag_calc        (o_tag_calc),
    .o_tag_valid       (o_tag_valid),
    .o_phase           (o_phase),
    .i_tag_exp         (i_tag_exp),
    .i_tag_exp_valid   (i_tag_exp_valid),
    .o_tag_match       (o_tag_match),
    .o_tag_match_valid (o_tag_match_valid)
  );

  initial begin
    i_key_sid      = '0;
    i_key_data     = '0;
    i_key_wr       = 1'b0;
    i_ctx_idle     = {STREAM_NUM{1'b1}};   // 全空闲：装载即 commit
    i_j0_data      = '0;
    i_j0_valid     = 1'b0;
    i_j0_sid       = '0;
    i_blk_adv      = 1'b0;
    i_blk_data     = '0;
    i_blk_valid    = 4'h0;
    i_tlast        = 1'b0;
    i_tuser        = '0;
    i_tag_exp      = '0;
    i_tag_exp_valid = 1'b0;
  end

  initial clk_data = 1'b0;
  always #2.5 clk_data = ~clk_data;

  initial begin
    rst_data_n = 1'b0;
    #100;
    rst_data_n = 1'b1;
  end

  //--------------------------------------------------------------------
  // 监视器（M2 H 脉冲 / M3 J0 回收 / M5 Tag / DEC 比对）
  //--------------------------------------------------------------------
  tb_scoreboard sb;
  int unsigned  n_tc_pass;
  int unsigned  n_tc_fail;

  int unsigned      h_we_cnt;
  logic [BLK_W-1:0] h_val_last;
  logic [1:0]       h_sid_last;
  int unsigned      j0_out_cnt;
  logic [BLK_W-1:0] j0_out_val;
  int unsigned      tag_pulse_cnt;
  logic [BLK_W-1:0] tag_val_last;
  int unsigned      match_pulse_cnt;
  logic             match_val_last;

  always @(negedge clk_data) begin
    if (rst_data_n !== 1'b1) begin
      h_we_cnt = 0; j0_out_cnt = 0; tag_pulse_cnt = 0; match_pulse_cnt = 0;
    end
    else begin
      if (w_h_we === 1'b1) begin
        h_we_cnt++;
        h_val_last = w_h_wdata;
        h_sid_last = w_h_sid;
      end
      if (w_j0_valid_m3 === 1'b1) begin
        j0_out_cnt++;
        j0_out_val = w_j0_enc_m3;
      end
      if (o_tag_valid === 1'b1) begin
        tag_pulse_cnt++;
        tag_val_last  = o_tag_calc;
      end
      if (o_tag_match_valid === 1'b1) begin
        match_pulse_cnt++;
        match_val_last = o_tag_match;
      end
    end
  end

  //--------------------------------------------------------------------
  // 驱动任务
  //--------------------------------------------------------------------
  task automatic t_key_load(input logic [1:0] sid, input logic [KEY_W-1:0] key);
    int guard;
    @(negedge clk_data);
    i_key_sid  = sid;
    i_key_data = key;
    i_key_wr   = 1'b1;
    guard = 0;
    forever begin
      @(negedge clk_data);
      if (o_key_ack === 1'b1) break;
      guard++;
      if (guard > 3000) begin
        sb.fail("t_key_load", $sformatf("no o_key_ack for sid=%0d within 3000 cycles", sid));
        break;
      end
    end
    i_key_wr = 1'b0;
  endtask

  task automatic t_wait_bank_flip(input int sid);
    logic old_sel;
    int   guard;
    old_sel = w_rk_bank_sel[sid];
    guard   = 0;
    while (w_rk_bank_sel[sid] === old_sel) begin
      @(negedge clk_data);
      guard++;
      if (guard > 3000) begin
        sb.fail("t_wait_bank_flip",
                $sformatf("o_rk_bank_sel[%0d] no flip within 3000 cycles", sid));
        return;
      end
    end
    $display("[REKEY] sid%0d 换钥全程 %0d 拍（含 M5 H 幂预计算固定等待）", sid, guard);
  endtask

  task automatic t_j0_inject(input logic [1:0] sid, input logic [BLK_W-1:0] j0);
    @(negedge clk_data);
    i_j0_data  = j0;
    i_j0_valid = 1'b1;
    i_j0_sid   = sid;
    @(negedge clk_data);
    i_j0_valid = 1'b0;
  endtask

  task automatic send_beat(input logic [511:0] data, input logic [3:0] mask,
                           input logic [47:0] tuser, input logic tlast);
    int guard;
    @(negedge clk_data);
    i_blk_adv   = 1'b1;
    i_blk_data  = data;
    i_blk_valid = mask;
    i_tuser     = tuser;
    i_tlast     = tlast;
    guard = 0;
    forever begin
      #1;
      if (o_blk_ready === 1'b1) break;
      @(negedge clk_data);
      guard++;
      if (guard > 3000) begin
        sb.fail("send_beat", "o_blk_ready 3000 拍未放行");
        break;
      end
    end
    @(posedge clk_data);
  endtask

  task automatic bus_idle();
    @(negedge clk_data);
    i_blk_adv   = 1'b0;
    i_blk_data  = '0;
    i_blk_valid = 4'h0;
    i_tlast     = 1'b0;
    i_tuser     = '0;
  endtask

  task automatic send_packet(input int sid, input byte_q_t stream,
                             input int aad_len, input int pt_len,
                             input int unsigned mode = 0);
    int           n_blks, n_beats;
    logic [511:0] data;
    logic [3:0]   mask;
    logic [47:0]  tuser;
    n_blks  = (stream.size() + 15) / 16;
    n_beats = (n_blks + 3) / 4;
    for (int i = 0; i < n_beats; i++) begin
      ghash_beat_pack(stream, i, data, mask);
      tuser = '0;
      if (i == 0) begin
        tuser[0]     = 1'b1;
        tuser[1]     = mode[5];            // mode[5]：err=1 多拍包（ST_GH_REJ 吞流用）
        tuser[3:2]   = sid[1:0];
        tuser[39:4]  = 36'(aad_len + pt_len);
        tuser[47:40] = 8'(aad_len);
      end
      if (i == 0 && mode[6]) begin
        // 组合矩阵：SOP 拍先以 adv=0 呈现 1 拍（(adv,ready,SOP)=(0,1,1)）
        begin
          int gw;
          gw = 0;
          while (o_blk_ready !== 1'b1 && gw < 600) begin
            @(negedge clk_data);
            gw++;
          end
        end
        @(negedge clk_data);
        i_blk_adv   = 1'b0;
        i_blk_data  = data;
        i_blk_valid = mask;
        i_tuser     = tuser;
        i_tlast     = 1'b0;
        @(negedge clk_data);
        i_tuser     = '0;
      end
      if (i == n_beats - 1 && mode[2] && n_beats > 1) begin
        // 组合矩阵：末拍 tlast 先以 adv=0 呈现 1 拍（(adv,ready,tlast)=(0,1,1)）
        @(negedge clk_data);
        i_blk_adv   = 1'b0;
        i_blk_data  = data;
        i_blk_valid = mask;
        i_tuser     = '0;
        i_tlast     = 1'b1;
        @(negedge clk_data);
        i_tlast     = 1'b0;
      end
      send_beat(data, mask, tuser, (i == n_beats - 1));
      if (i == 0 && mode[0] && n_beats > 1) begin
        // 组合矩阵：SOP 消费后插 1 拍 adv=0 气泡
        @(negedge clk_data);
        i_blk_adv = 1'b0;
        @(negedge clk_data);
      end
      if (i == 0 && mode[1] && n_beats > 1) begin
        // 组合矩阵：mask=0 空拍（beat_use&&rep_n==0 边界）
        send_beat(512'h0, 4'h0, '0, 1'b0);
      end
    end
    if (!mode[3]) bus_idle();
  endtask

  task automatic tag_exp_write(input logic [BLK_W-1:0] exp);
    @(negedge clk_data);
    i_tag_exp       = exp;
    i_tag_exp_valid = 1'b1;
    @(negedge clk_data);
    i_tag_exp_valid = 1'b0;
  endtask

  task automatic wait_tag_pulse(input int timeout_cyc, output bit ok);
    int guard;
    guard = 0;
    while (tag_pulse_cnt == 0) begin
      @(negedge clk_data);
      guard++;
      if (guard > timeout_cyc) break;
    end
    ok = (tag_pulse_cnt != 0);
  endtask

  function automatic golden_vec find_vec(golden_parser p, string id);
    foreach (p.vecs[i])
      if (p.vecs[i].id == id) return p.vecs[i];
    return null;
  endfunction

  //--------------------------------------------------------------------
  // 联合链单向量：key 装载→H 供给→J0 插槽→GHASH 流→Tag 比对→DEC 正反
  //--------------------------------------------------------------------
  int unsigned g_tag_mism;

  task automatic run_chain_vec(input golden_vec v, input int sid, input int unsigned mode = 0);
    logic [BLK_W-1:0] j0_blk, tag_golden;
    int unsigned      h0, j0c0;
    bit               okp;

    // J0 = IV ‖ 0^31 ‖ 1（§3.1；96bit IV → 128b 块，byte0=[127:120]）
    j0_blk = '0;
    for (int i = 0; i < 12; i++) j0_blk[127-8*i -: 8] = v.iv[i];
    j0_blk[31:0] = 32'h0000_0001;
    tag_golden = bytes_to_blk(v.tag, 0);

    $display("[CHAIN] %s : sid=%0d AAD_LEN=%0d PT_LEN=%0d KEY=%02x… TAG=%032x",
             v.id, sid, v.aad_len, v.pt_len, v.key[0], tag_golden);

    h0   = h_we_cnt;
    j0c0 = j0_out_cnt;

    // ① M2 装载（EXPAND→H_CALC→LOAD→COMMIT〔T-L7〕，含 H 幂预计算固定等待）
    t_key_load(sid, bytes_to_blk(v.key, 0));
    t_wait_bank_flip(sid);
    if (h_we_cnt != h0 + 1) begin
      g_tag_mism++;
      sb.fail(v.id, $sformatf("M2 o_h_we 脉冲数=%0d（期望恰 1）", h_we_cnt - h0));
    end
    else begin
      $display("[H-SUP] %s : o_h_we sid=%0d H=%032x（与 golden H %s）",
               v.id, h_sid_last, h_val_last,
               (h_val_last === bytes_to_blk(v.h, 0)) ? "一致" : "不一致");
      if (h_val_last !== bytes_to_blk(v.h, 0)) begin
        g_tag_mism++;
        sb.fail($sformatf("%s.H", v.id),
                $sformatf("expect='%032x' actual='%032x'", bytes_to_blk(v.h, 0), h_val_last));
      end
    end

    // ② M3 J0 插槽（R-6 方案①：回收脉冲 1 拍、早于包尾）
    t_j0_inject(sid, j0_blk);
    begin
      int guard;
      guard = 0;
      while (j0_out_cnt == j0c0) begin
        @(negedge clk_data);
        guard++;
        if (guard > 200) begin
          g_tag_mism++;
          sb.fail(v.id, "M3 o_j0_valid 回收脉冲未出现（200 拍）");
          break;
        end
      end
    end

    // ③ GHASH 流 + Tag（mode[4]：期望 Tag 早到——calc 未完即写期望〔U-2 早到，
    //   覆盖 (w_tag_done_r && w_tag_exp_v)=(0,1) 组合〕；期望值=golden TAG 不变）
    tag_pulse_cnt = 0;
    if (mode[4]) tag_exp_write(tag_golden);
    send_packet(sid, concat_q(v.aad, v.ct), v.aad_len, v.pt_len, mode);
    wait_tag_pulse(500, okp);
    if (!okp) begin
      g_tag_mism++;
      sb.fail(v.id, "o_tag_valid 未出现（500 拍超时）");
    end
    else begin
      if (tag_val_last !== tag_golden) begin
        g_tag_mism++;
        sb.fail($sformatf("%s.TAG", v.id),
                $sformatf("expect='%032x' actual='%032x'", tag_golden, tag_val_last));
      end
      else begin
        $display("[TAG] %s : o_tag_calc=%032x == golden TAG PASS", v.id, tag_val_last);
      end
    end

    // ④ DEC 正（golden TAG）/反（篡改）：期望写与 Tag 计算「双就绪一次性配对」
    //   〔TB-DEC-PAIR 修复；ghash_core.sv:619-623 双清位语义〕——每次写期望前先重发
    //   同包补足配对 Tag 计算（SOP 重启 GHASH〔w_y_acc<=i_y_init〕、E_K(J0) 按 sid
    //   锁存复用 → 新 Tag 计算=golden TAG），杜绝「DEC- 写期望无配对计算」与
    //   「孤儿期望滞留 w_tag_exp_v 污染下一向量」；对齐 tb_unit_ghash_core DEC-NEG
    //   用法（先重发包出新 Tag 计算、再迟到写篡改期望）。判据语义不变：正 1/1、反 1/0。
    repeat (5) @(negedge clk_data);
    // DEC+：重发同包（配对 Tag 计算）→ 写 golden 期望 → 1 拍比对脉冲 match=1
    tag_pulse_cnt = 0;
    send_packet(sid, concat_q(v.aad, v.ct), v.aad_len, v.pt_len);
    wait_tag_pulse(500, okp);
    if (!okp) begin
      g_tag_mism++;
      sb.fail($sformatf("%s.DEC+", v.id), "配对 Tag 计算未出现（重发包 500 拍超时）");
    end
    else begin
      match_pulse_cnt = 0;
      tag_exp_write(tag_golden);
      repeat (10) @(negedge clk_data);
      if (match_pulse_cnt != 1 || match_val_last !== 1'b1) begin
        g_tag_mism++;
        sb.fail($sformatf("%s.DEC+", v.id),
                $sformatf("正用例：pulse_cnt=%0d match=%0b（期望 1/1）", match_pulse_cnt, match_val_last));
      end
    end
    // DEC-：重发同包（新 Tag 计算）→ 迟到写篡改期望 → 1 拍比对脉冲 match=0
    //   （配对后双清位，无孤儿期望滞留，下一向量 Tag 提交不被隐藏比对污染）
    tag_pulse_cnt = 0;
    send_packet(sid, concat_q(v.aad, v.ct), v.aad_len, v.pt_len);
    wait_tag_pulse(500, okp);
    if (!okp) begin
      g_tag_mism++;
      sb.fail($sformatf("%s.DEC-", v.id), "配对 Tag 计算未出现（重发包 500 拍超时）");
    end
    else begin
      match_pulse_cnt = 0;
      tag_exp_write(tag_golden ^ 128'h80);
      repeat (10) @(negedge clk_data);
      if (match_pulse_cnt != 1 || match_val_last !== 1'b0) begin
        g_tag_mism++;
        sb.fail($sformatf("%s.DEC-", v.id),
                $sformatf("反用例：pulse_cnt=%0d match=%0b（期望 1/0）", match_pulse_cnt, match_val_last));
      end
    end
  endtask

  //--------------------------------------------------------------------
  // 主流程
  //--------------------------------------------------------------------
  initial begin
    golden_parser p;
    golden_vec    v;
    string        want_ids[4];
    int unsigned  n0;

    sb         = new();
    n_tc_pass  = 0;
    n_tc_fail  = 0;
    g_tag_mism = 0;

    if (!$value$plusargs("GCM_FILE=%s", gcm_file))
      gcm_file = "../tools/golden/vectors/gcm_vectors_v0.txt";
    if (!$value$plusargs("LOCK_FILE=%s", lock_file))
      lock_file = "../tools/golden/gmssl.version.lock";

    $display("================================================================");
    $display("TB_UNIT_GHASH_TAG：M2+M3+M5 联合链 E_K(J0) 依赖 Tag 路径（TC-GCM-1）");
    $display("  gcm_file  = %s", gcm_file);
    $display("  lock_file = %s", lock_file);
    $display("================================================================");

    p = new(sb);
    p.parse_file(gcm_file);
    p.check_fingerprint(lock_file);
    if (sb.err_cnt != 0) begin
      $display("[GOLDEN] golden 文件自检失败（err=%0d），终止比对（§2.3）", sb.err_cnt);
      sb.report_first_fail();
      $display("TB_RESULT: FAIL (err=%0d)", sb.err_cnt);
      $finish;
    end

    wait (rst_data_n === 1'b1);
    @(negedge clk_data);

    n0          = g_tag_mism;
    want_ids[0] = "GCM-D01";   // AAD 1B 非对齐
    want_ids[1] = "GCM-D03";   // AAD 13B / 尾块 17B 非对齐
    want_ids[2] = "GCM-D05";   // AAD 21B / 尾块 1B
    want_ids[3] = "GCM-D09";   // 12 块长链（多窗）
    foreach (want_ids[i]) begin
      v = find_vec(p, want_ids[i]);
      if (v == null) begin
        g_tag_mism++;
        sb.fail(want_ids[i], "向量不在 golden 文件中");
        continue;
      end
      run_chain_vec(v, i);     // sid0..3 各流独立 KEY/H/J0
    end

    $display("[TESTCASE] TC-GCM-1-TAG : %s (tag_mism=%0d / 4 向量)",
             (g_tag_mism == 0) ? "PASS" : "FAIL", g_tag_mism);
    if (g_tag_mism == 0) n_tc_pass++;
    else begin n_tc_fail++; sb.report_first_fail(); end

    //----------------------------------------------------------------
    // TC-GCM-1-TAG-MX（第二轮 B 类·握手组合矩阵）：同 golden 向量换时序注入
    // （气泡拍/mask=0 空拍/tlast 驻留/背靠背零隙），Tag 期望=golden TAG 字段不变。
    //----------------------------------------------------------------
    begin
      int unsigned n_mx, n0x;
      n_mx = 0;
      v = find_vec(p, "GCM-D09");          // 12 块长链（多拍，注入点足）
      if (v == null) sb.fail("TC-GCM-1-TAG-MX", "GCM-D09 not found");
      else begin
        int unsigned msel[4];
        msel[0] = 1; msel[1] = 2; msel[2] = 4; msel[3] = 64;
        for (int m = 0; m < 4; m++) begin
          n0x = g_tag_mism;
          run_chain_vec(v, 0, msel[m]);
          if (g_tag_mism != n0x) n_mx++;
          else $display("[TESTCASE] TC-GCM-1-TAG-MX-%0d : PASS (mode=0x%0x)", m, msel[m]);
        end
        // MX-4：期望 Tag 早到（写期望先于 Tag 计算完成，L638 (0,1) 组合）
        n0x = g_tag_mism;
        run_chain_vec(v, 0, 16);
        if (g_tag_mism != n0x) n_mx++;
        else $display("[TESTCASE] TC-GCM-1-TAG-MX-4 : PASS (期望 Tag 早到)");
        // MX-5：多拍 err 包 → ST_GH_REJ 吞流（L222 REJ 组合）；期望：无 Tag 脉冲
        begin
          int unsigned tp5;
          tag_pulse_cnt = 0;
          send_packet(0, concat_q(v.aad, v.ct), v.aad_len, v.pt_len, 32);  // err=1
          repeat (20) @(negedge clk_data);
          tp5 = tag_pulse_cnt;
          if (tp5 != 0) begin
            n_mx++;
            sb.fail("TC-GCM-1-TAG-MX-5",
                    $sformatf("多拍 err 包产生 %0d 个 Tag 脉冲（期望 0）", tp5));
          end
          else $display("[TESTCASE] TC-GCM-1-TAG-MX-5 : PASS (多拍 err→REJ，无 Tag)");
        end
      end
      $display("[TESTCASE] TC-GCM-1-TAG-MX : %s (mismatch=%0d)",
               (n_mx == 0) ? "PASS" : "FAIL", n_mx);
      if (n_mx == 0) n_tc_pass++;
      else begin n_tc_fail++; sb.report_first_fail(); end
    end

    $display("================================================================");
    $display("用例汇总：total=%0d PASS=%0d FAIL=%0d", n_tc_pass + n_tc_fail, n_tc_pass, n_tc_fail);
    $display("[GCM1] TC-GCM-1（联合链 Tag）：Tag 不一致数=%0d（判据=0）", g_tag_mism);
    if (sb.err_cnt == 0) begin
      $display("ALL TESTS PASSED");
      $display("TB_RESULT: PASS");
    end
    else begin
      sb.report_first_fail();
      $display("TB_RESULT: FAIL (err=%0d)", sb.err_cnt);
    end
    $display("================================================================");
    $finish;
  end

endmodule
