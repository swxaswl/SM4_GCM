//======================================================================
// tb/unit/tb_unit_ghash_core.sv — M5 ghash_core 单元测试平台（TC-GCM-1）
// 状态：GHASH_Y 中间值逐块比对 + Tag 路径 + DEC 比对正反 + ST_GH_REJ 拒收
// 依据：PROJECT_RULES §7；doc/verification_matrix.md TC-GCM-1 判据
//       （GHASH 中间值 y 与 Tag 比对不一致数=0，≥4 向量，含 AAD 1/7/13B 非对齐、
//       尾块非对齐）；doc/verification_plan_draft_v0.2.md §3；
//       rtl/ghash_core/ghash_core.sv 接口契约（ICD §3 TUSER、i_blk_adv/o_blk_ready
//       推进式握手、E_K(J0) 插槽、DEC 比对契约、ST_GH_REJ）；
//       tools/golden/vectors/gcm_vectors_v0.txt（期望值唯一来源〔§7.3〕）+
//       expected_file_format.md §3.1（GHASH_Y 块序/右补零）。
// 红线（§7.3）：期望值只来自 golden 字段（GHASH_Y/KS/H/TAG）；采样输出端口比对，
//       禁止读 DUT 内部信号生成期望。
// 用例矩阵：
//   TC-GCM-1  ：16 条向量（GCM-D01..D12 定向 + GCM-R001..R004 随机；含 AAD 1/7/13B
//               非对齐、AAD/尾块非对齐）按 AAD_LEN/PKT_LEN 切分流驱动；
//               ① GHASH_Y 可观测点（窗口末块）逐块比对 + 终值比对；
//               ② Tag 路径：i_j0_enc 插槽送激励（=KS 第 1 块，golden 字段），
//                  o_tag_calc == GHASH_Y 末块 ⊕ 激励（Tag=GHASH⊕E_K(J0) 路径核对）；
//               ③ DEC 比对正用例（期望 Tag 迟到到达）：o_tag_match_valid 脉冲 +
//                  o_tag_match=1（期望 Tag=golden GHASH_Y 末块⊕插槽激励）。
//   TC-GCM-1-DEC：期望 Tag 早到（U-2）→ 比对通过脉冲；篡改 Tag → 失败脉冲
//                  （o_tag_match=0）；不发期望 Tag → 无比对脉冲（ENC 侧语义）。
//   TC-GCM-1-REJ：err=1 包（ST_GH_REJ）不进 GHASH——无 o_tag_valid、o_y_acc 不变，
//                  其后正常包不受污染（恢复核对 GCM-D03 全链）。
// 观测点说明（如实记录）：RTL 4 路窗口公式 Y'=(X1⊕Y)H⁴⊕X2·H³⊕X3·H²⊕X4·H 仅在
//       窗口末暴露 y（Y 链 3 级回环 II=3，窗口内逐块中间值不可观测）→ GHASH_Y 比对
//       在 TB 侧窗口模型（ghash_stream_pkg::ghash_window_ends）给出的窗口末块下标处
//       执行；小向量（窗口=1 块）全链逐块可观测。
// 吞吐激励（R-M5-1 单/多流聚合）：裁决后补，本 TB 留扩展点（send_packet 可加
//       背靠背/间隙参数），不预先实现。
// PASS 标记（§6）：ALL TESTS PASSED / TB_RESULT: PASS
// 编制：小孙（仿真验证）| 日期：2026-12-07
//======================================================================
`timescale 1ns / 1ps

module tb_unit_ghash_core;

  import tb_utils_pkg::*;
  import golden_file_pkg::*;
  import ghash_stream_pkg::*;

  localparam int STREAM_NUM = 4;
  localparam int BLK_W      = 128;

  //--------------------------------------------------------------------
  // golden 文件（plusarg 可覆盖）
  //--------------------------------------------------------------------
  string gcm_file;
  string lock_file;
  bit    rev_pack;      // +REV_PACK=1：诊断模式（反向 lane 打包），不参与判定
  bit    dbg_en;        // +DBG=1：拍消费时打印 DUT 内部状态（调试用，不参与判定）
  string vec_only;      // +VEC_ONLY=<ID>：只跑单向量（调试用）

  //--------------------------------------------------------------------
  // 时钟/复位
  //--------------------------------------------------------------------
  logic clk_data;
  logic rst_data_n;

  //--------------------------------------------------------------------
  // DUT（M5 ghash_core）接口
  //--------------------------------------------------------------------
  logic                  i_h_we;
  logic [BLK_W-1:0]      i_h_wdata;
  logic [1:0]            i_h_sid;
  logic                  i_blk_adv;
  logic [511:0]          i_blk_data;
  logic [3:0]            i_blk_valid;
  logic                  i_tlast;
  logic [47:0]           i_tuser;
  logic [BLK_W-1:0]      i_y_init;
  logic                  o_blk_ready;
  logic [BLK_W-1:0]      i_j0_enc;
  logic                  i_j0_valid;
  logic [1:0]            i_j0_sid;
  logic [BLK_W-1:0]      o_y_acc;
  logic [BLK_W-1:0]      o_tag_calc;
  logic                  o_tag_valid;
  logic [1:0]            o_phase;
  logic [BLK_W-1:0]      i_tag_exp;
  logic                  i_tag_exp_valid;
  logic                  o_tag_match;
  logic                  o_tag_match_valid;

  ghash_core u_dut (
    .clk_data          (clk_data),
    .rst_data_n        (rst_data_n),
    .i_h_we            (i_h_we),
    .i_h_wdata         (i_h_wdata),
    .i_h_sid           (i_h_sid),
    .i_blk_adv         (i_blk_adv),
    .i_blk_data        (i_blk_data),
    .i_blk_valid       (i_blk_valid),
    .i_tlast           (i_tlast),
    .i_tuser           (i_tuser),
    .i_y_init          (i_y_init),
    .o_blk_ready       (o_blk_ready),
    .i_j0_enc          (i_j0_enc),
    .i_j0_valid        (i_j0_valid),
    .i_j0_sid          (i_j0_sid),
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
    i_h_we          = 1'b0;
    i_h_wdata       = '0;
    i_h_sid         = '0;
    i_blk_adv       = 1'b0;
    i_blk_data      = '0;
    i_blk_valid     = 4'h0;
    i_tlast         = 1'b0;
    i_tuser         = '0;
    i_y_init        = '0;                 // 标准语义 GHASH 初值 Y=0
    i_j0_enc        = '0;
    i_j0_valid      = 1'b0;
    i_j0_sid        = '0;
    i_tag_exp       = '0;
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
  // 自检记分板 + 监视器
  //--------------------------------------------------------------------
  tb_scoreboard sb;
  int unsigned  n_tc_pass;
  int unsigned  n_tc_fail;

  logic [BLK_W-1:0] y_obs[$];        // o_y_acc 变化序列（窗口提交观测）
  logic [BLK_W-1:0] y_prev;
  int unsigned      tag_pulse_cnt;
  logic [BLK_W-1:0] tag_val_last;
  int unsigned      match_pulse_cnt;
  logic             match_val_last;

  always @(negedge clk_data) begin
    if (rst_data_n !== 1'b1) begin
      y_prev          = o_y_acc;
      tag_pulse_cnt   = 0;
      match_pulse_cnt = 0;
    end
    else begin
      if (o_tag_valid === 1'b1) begin
        tag_pulse_cnt++;
        tag_val_last  = o_tag_calc;
      end
      if (o_tag_match_valid === 1'b1) begin
        match_pulse_cnt++;
        match_val_last = o_tag_match;
      end
      if (o_y_acc !== y_prev) y_obs.push_back(o_y_acc);
      y_prev = o_y_acc;
    end
  end

  //--------------------------------------------------------------------
  // 驱动任务（推进式握手：i_blk_adv 保持至 o_blk_ready，消费沿=posedge）
  //--------------------------------------------------------------------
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
      #1;                                   // 拍中稳定后采样 o_blk_ready
      if (o_blk_ready === 1'b1) break;
      @(negedge clk_data);
      guard++;
      if (guard > 3000) begin               // 防挂死：反压 3000 拍未放行即报错脱出
        sb.fail("send_beat", $sformatf("o_blk_ready 3000 拍未放行（tuser=%012x tlast=%0b）",
                                       tuser, tlast));
        break;
      end
    end
    @(posedge clk_data);                    // 消费沿
    if (dbg_en) begin
      #1;
      $display("  [DBG][%0t] beat consumed: state=%0d aad_l=%0d data_l=%0d carry_cnt=%0d rep_n=%0d asm=%0d gap=%0d tlast=%0d",
               $time, u_dut.w_state, u_dut.w_aad_left, u_dut.w_data_left,
               u_dut.w_carry_cnt, u_dut.w_rep_n, u_dut.w_asm_cnt, u_dut.w_gap, tlast);
    end
  endtask

  task automatic bus_idle();
    @(negedge clk_data);
    i_blk_adv   = 1'b0;
    i_blk_data  = '0;
    i_blk_valid = 4'h0;
    i_tlast     = 1'b0;
    i_tuser     = '0;
  endtask

  // 1 包：字节流 = AAD||CT（按 AAD_LEN/PKT_LEN 切分由 DUT 完成，PKT_LEN=AAD+载荷〔D-7〕）
  // mode（TC-GCM-1-MX 组合矩阵用，缺省 0=原行为）：
  //   [0] beat0 后插 1 拍 adv=0 气泡；[1] beat0 后插 1 拍 mask=0 空拍（adv=1 零块）
  //   [2] 末拍先以 adv=0 呈现 1 拍（tlast 驻留）再消费；[3] 结尾不 bus_idle（背靠背）
  task automatic send_packet(input int sid, input bit err, input byte_q_t stream,
                             input int aad_len, input int pt_len,
                             input int unsigned mode = 0);
    int           n_blks, n_beats;
    logic [511:0] data;
    logic [3:0]   mask;
    logic [47:0]  tuser;
    n_blks  = (stream.size() + 15) / 16;
    n_beats = (n_blks + 3) / 4;
    for (int i = 0; i < n_beats; i++) begin
      if (rev_pack) ghash_beat_pack_rev(stream, i, data, mask);
      else          ghash_beat_pack(stream, i, data, mask);
      tuser = '0;
      if (i == 0) begin
        tuser[0]     = 1'b1;               // SOP
        tuser[1]     = err;
        tuser[3:2]   = sid[1:0];
        tuser[39:4]  = 36'(aad_len + pt_len);   // PKT_LEN=AAD+载荷〔D-7〕
        tuser[47:40] = 8'(aad_len);
      end
      if (i == 0 && mode[6]) begin
        // 组合矩阵：SOP 拍先以 adv=0 呈现 1 拍（(adv,ready,SOP)=(0,1,1)，L565 IDLE 臂）
        // 等 o_blk_ready=1 再驻留（h_ready 门控未就绪时 ready=0 会错采 (0,0,1)）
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
        // 组合矩阵：SOP 消费后插 1 拍 adv=0 气泡（ready 口不采样、输出保持）
        @(negedge clk_data);
        i_blk_adv = 1'b0;
        @(negedge clk_data);
      end
      if (i == 0 && mode[1] && n_beats > 1) begin
        // 组合矩阵：mask=0 空拍（adv=1 但零块，beat_use&&rep_n==0 边界）
        send_beat(512'h0, 4'h0, '0, 1'b0);
      end
    end
    if (!mode[3]) bus_idle();
  endtask

  task automatic h_write(input int sid, input logic [BLK_W-1:0] h);
    @(negedge clk_data);
    i_h_we    = 1'b1;
    i_h_wdata = h;
    i_h_sid   = sid[1:0];
    @(negedge clk_data);
    i_h_we    = 1'b0;
  endtask

  task automatic j0_write(input int sid, input logic [BLK_W-1:0] j0_enc);
    @(negedge clk_data);
    i_j0_valid = 1'b1;
    i_j0_enc   = j0_enc;
    i_j0_sid   = sid[1:0];
    @(negedge clk_data);
    i_j0_valid = 1'b0;
  endtask

  task automatic tag_exp_write(input logic [BLK_W-1:0] exp);
    @(negedge clk_data);
    i_tag_exp       = exp;
    i_tag_exp_valid = 1'b1;
    @(negedge clk_data);
    i_tag_exp_valid = 1'b0;
  endtask

  // 等待 o_tag_valid 脉冲（超时返回 0）
  task automatic wait_tag_pulse(input int timeout_cyc, output bit ok);
    int guard;
    ok    = (tag_pulse_cnt != 0);
    guard = 0;
    while (tag_pulse_cnt == 0) begin
      @(negedge clk_data);
      guard++;
      if (guard > timeout_cyc) break;
    end
    ok = (tag_pulse_cnt != 0);
  endtask

  //--------------------------------------------------------------------
  // golden 期望值：向量查找 + GHASH_Y 块提取
  //--------------------------------------------------------------------
  function automatic golden_vec find_vec(golden_parser p, string id);
    foreach (p.vecs[i])
      if (p.vecs[i].id == id) return p.vecs[i];
    return null;
  endfunction

  //--------------------------------------------------------------------
  // 单向量主用例（GHASH_Y 观测点比对 + Tag 路径 + DEC 迟到正用例）
  //--------------------------------------------------------------------
  int unsigned g_y_cmp;        // GHASH_Y 累计比对点
  int unsigned g_y_mism;       // GHASH_Y 累计不一致
  int unsigned g_tag_mism;     // Tag 累计不一致

  task automatic run_vector(input golden_vec v, input int sid, input int unsigned mode = 0);
    byte_q_t      stream;
    int           n_aad_blk, n_ct_blk;
    int           ends[$];
    logic [BLK_W-1:0] j0_stim, y_last, exp_tag;
    int unsigned  n0_mism, n0_tag;
    bit           okp;

    stream   = concat_q(v.aad, v.ct);
    n_aad_blk = (v.aad_len + 15) / 16;
    n_ct_blk  = (v.pt_len + 15) / 16;
    ghash_window_ends(n_aad_blk, n_ct_blk, ends);
    // 插槽激励 = KS 第 1 块（golden 字段；E_K(J0) 真值在 tb_unit_ghash_tag 联合链核对）
    j0_stim = bytes_to_blk(v.ks, 0);
    y_last  = y_entry(v.ghash_y, v.ghash_y_n - 1);
    exp_tag = y_last ^ j0_stim;

    $display("[VEC] %s : sid=%0d AAD_LEN=%0d PT_LEN=%0d blk_aad=%0d blk_ct=%0d 观测点=%0d %p",
             v.id, sid, v.aad_len, v.pt_len, n_aad_blk, n_ct_blk, ends.size(), ends);

    n0_mism     = g_y_mism;
    n0_tag      = g_tag_mism;
    y_obs.delete();
    h_write(sid, bytes_to_blk(v.h, 0));
    j0_write(sid, j0_stim);
    tag_pulse_cnt = 0;

    send_packet(sid, 1'b0, stream, v.aad_len, v.pt_len, mode);

    // ---- 等流水排空（Tag 脉冲为末窗提交锚点），再做 ①/② 比对 ----
    wait_tag_pulse(200, okp);
    repeat (2) @(negedge clk_data);

    // ---- ① GHASH_Y 可观测点（窗口末块）比对 ----
    begin
      int cmp_n;
      // 观测序列对齐：若首元素为 Y 初值 0（SOP 初始化沿残留）且其后长度吻合则跳过
      if (y_obs.size() == ends.size() + 1 && y_obs[0] == '0) void'(y_obs.pop_front());
      cmp_n = (y_obs.size() < ends.size()) ? y_obs.size() : ends.size();
      if (y_obs.size() != ends.size())
        sb.fail(v.id, $sformatf("GHASH_Y 观测点数=%0d != 窗口数=%0d（y 变化序列）",
                                y_obs.size(), ends.size()));
      for (int i = 0; i < cmp_n; i++) begin
        logic [BLK_W-1:0] exp_y;
        exp_y = y_entry(v.ghash_y, ends[i]);
        g_y_cmp++;
        if (y_obs[i] !== exp_y) begin
          g_y_mism++;
          if (g_y_mism == 1)
            sb.fail($sformatf("%s.GHASH_Y blk=%0d", v.id, ends[i] + 1),
                    $sformatf("expect='%032x' actual='%032x'", exp_y, y_obs[i]));
          $display("[YCHK][MISM] %s blk=%0d exp=%032x act=%032x", v.id, ends[i] + 1, exp_y, y_obs[i]);
        end
        else begin
          $display("[YCHK] %s blk=%0d exp=act=%032x", v.id, ends[i] + 1, exp_y);
        end
      end
    end

    // ---- ② Tag 路径（Tag = GHASH ⊕ 插槽激励）----
    if (!okp) begin
      g_tag_mism++;
      sb.fail(v.id, "o_tag_valid 未出现（200 拍超时）");
    end
    else begin
      g_y_cmp++;
      if (tag_val_last !== exp_tag) begin
        g_tag_mism++;
        sb.fail($sformatf("%s.TAG", v.id),
                $sformatf("expect='%032x' actual='%032x' (=GHASH_Y_last⊕j0_stim)", exp_tag, tag_val_last));
      end
      else begin
        $display("[TAG] %s : o_tag_calc=%032x PASS", v.id, tag_val_last);
      end
    end

    // ---- ③ DEC 比对正用例（期望 Tag 迟到）----
    repeat (5) @(negedge clk_data);
    match_pulse_cnt = 0;
    tag_exp_write(exp_tag);
    repeat (10) @(negedge clk_data);
    if (match_pulse_cnt != 1 || match_val_last !== 1'b1) begin
      g_tag_mism++;
      sb.fail($sformatf("%s.DEC+", v.id),
              $sformatf("期望 Tag 迟到比对：pulse_cnt=%0d match=%0b（期望 1/1）",
                        match_pulse_cnt, match_val_last));
    end
    else begin
      $display("[DEC+] %s : o_tag_match=1（迟到正用例）PASS", v.id);
    end

    $display("[TESTCASE] TC-GCM-1-%s : %s (y_mism=%0d tag_mism=%0d)",
             v.id, (g_y_mism == n0_mism && g_tag_mism == n0_tag) ? "PASS" : "FAIL",
             g_y_mism - n0_mism, g_tag_mism - n0_tag);
  endtask

  //--------------------------------------------------------------------
  // 主流程
  //--------------------------------------------------------------------
  initial begin
    golden_parser p;
    golden_vec    v;
    string        want_ids[$];
    string        id;
    int           sid;
    int unsigned  n_dec_mism, n_rej_mism;
    int unsigned  tag_cnt0;
    bit           okp2;
    logic [BLK_W-1:0] y_before;

    sb        = new();
    n_tc_pass = 0;
    n_tc_fail = 0;
    g_y_cmp   = 0;
    g_y_mism  = 0;
    g_tag_mism = 0;

    if (!$value$plusargs("GCM_FILE=%s", gcm_file))
      gcm_file = "../tools/golden/vectors/gcm_vectors_v0.txt";
    if (!$value$plusargs("LOCK_FILE=%s", lock_file))
      lock_file = "../tools/golden/gmssl.version.lock";
    rev_pack = $test$plusargs("REV_PACK");
    dbg_en   = $test$plusargs("DBG");
    if (!$value$plusargs("VEC_ONLY=%s", vec_only)) vec_only = "";

    $display("================================================================");
    $display("TB_UNIT_GHASH_CORE：M5 GHASH/GF(2^128) 单元（TC-GCM-1）");
    $display("  gcm_file  = %s", gcm_file);
    $display("  lock_file = %s", lock_file);
    $display("  rev_pack  = %0d（1=诊断模式反向 lane 打包，不参与判定）", rev_pack);
    $display("================================================================");

    // 0) golden 文件格式自检 + 版本指纹对账（D4，§2.3）——通过前不判 RTL 缺陷
    p = new(sb);
    p.parse_file(gcm_file);
    p.check_fingerprint(lock_file);
    if (sb.err_cnt != 0) begin
      $display("[GOLDEN] golden 文件自检失败（err=%0d），期望值不可信，终止比对（§2.3）", sb.err_cnt);
      sb.report_first_fail();
      $display("TB_RESULT: FAIL (err=%0d)", sb.err_cnt);
      $finish;
    end
    $display("[GOLDEN] 向量总数=%0d（SM4-GCM）", p.vecs.size());

    wait (rst_data_n === 1'b1);
    @(negedge clk_data);

    //----------------------------------------------------------------
    // TC-GCM-1：16 条向量（D01..D12 定向 + R001..R004 随机；AAD 1/7/13B 非对齐、
    // 尾块非对齐 D03(PT=17B)/D05(PT=1B) 等）；sid 轮转 0..3 覆盖每流 H 幂表
    //----------------------------------------------------------------
    want_ids.delete();
    for (int d = 1; d <= 12; d++) want_ids.push_back($sformatf("GCM-D%02d", d));
    for (int r = 1; r <= 4;  r++) want_ids.push_back($sformatf("GCM-R%03d", r));

    sid = 0;
    foreach (want_ids[i]) begin
      id = want_ids[i];
      if (vec_only != "" && id != vec_only) begin
        sid = (sid + 1) % STREAM_NUM;
        continue;
      end
      v  = find_vec(p, id);
      if (v == null) begin
        sb.fail(id, "向量不在 golden 文件中");
        continue;
      end
      run_vector(v, sid);
      sid = (sid + 1) % STREAM_NUM;
    end
    $display("[GCM1] TC-GCM-1 : GHASH_Y 比对点=%0d 不一致=%0d；Tag 不一致=%0d（判据=0，向量=%0d）",
             g_y_cmp, g_y_mism, g_tag_mism, want_ids.size());
    if (g_y_mism == 0 && g_tag_mism == 0 && sb.err_cnt == 0) n_tc_pass++;
    else begin n_tc_fail++; sb.report_first_fail(); end

    //----------------------------------------------------------------
    // TC-GCM-1-DEC：早到正用例 / 篡改负用例 / 不发期望 Tag 无比对脉冲
    //----------------------------------------------------------------
    n_dec_mism = 0;
    if (vec_only != "") begin
      $display("[TESTCASE] TC-GCM-1-DEC : SKIP (VEC_ONLY 调试模式)");
    end
    else begin
    v = find_vec(p, "GCM-D07");
    if (v == null) sb.fail("TC-GCM-1-DEC", "GCM-D07 not found");
    else begin
      // ① 早到（U-2）：SOP 后即送期望 Tag，calc 晚出 → 双就绪后 1~2 拍出比对脉冲
      y_obs.delete();
      h_write(0, bytes_to_blk(v.h, 0));
      j0_write(0, bytes_to_blk(v.ks, 0));
      tag_pulse_cnt = 0;
      tag_exp_write(y_entry(v.ghash_y, v.ghash_y_n - 1) ^ bytes_to_blk(v.ks, 0));
      match_pulse_cnt = 0;
      send_packet(0, 1'b0, concat_q(v.aad, v.ct), v.aad_len, v.pt_len);
      repeat (20) @(negedge clk_data);
      if (match_pulse_cnt != 1 || match_val_last !== 1'b1) begin
        n_dec_mism++;
        sb.fail("TC-GCM-1-DEC-EARLY",
                $sformatf("早到比对：pulse_cnt=%0d match=%0b（期望 1/1）", match_pulse_cnt, match_val_last));
      end
      else $display("[DEC+] EARLY : o_tag_match=1 PASS");

      // ② 篡改 Tag（负用例）：期望 Tag 末字节翻转 → 比对失败脉冲
      y_obs.delete();
      h_write(0, bytes_to_blk(v.h, 0));
      j0_write(0, bytes_to_blk(v.ks, 0));
      tag_pulse_cnt = 0;
      send_packet(0, 1'b0, concat_q(v.aad, v.ct), v.aad_len, v.pt_len);
      wait_tag_pulse(200, okp2);
      repeat (5) @(negedge clk_data);
      match_pulse_cnt = 0;
      tag_exp_write((y_entry(v.ghash_y, v.ghash_y_n - 1) ^ bytes_to_blk(v.ks, 0)) ^ 128'h1);
      repeat (10) @(negedge clk_data);
      if (match_pulse_cnt != 1 || match_val_last !== 1'b0) begin
        n_dec_mism++;
        sb.fail("TC-GCM-1-DEC-NEG",
                $sformatf("篡改比对：pulse_cnt=%0d match=%0b（期望 1/0）", match_pulse_cnt, match_val_last));
      end
      else $display("[DEC-] TAMPER : o_tag_match=0 PASS");

      // ③ 不发期望 Tag（ENC 侧）→ 无比对脉冲
      y_obs.delete();
      h_write(0, bytes_to_blk(v.h, 0));
      j0_write(0, bytes_to_blk(v.ks, 0));
      tag_pulse_cnt = 0;
      send_packet(0, 1'b0, concat_q(v.aad, v.ct), v.aad_len, v.pt_len);
      wait_tag_pulse(200, okp2);
      match_pulse_cnt = 0;
      repeat (20) @(negedge clk_data);
      if (match_pulse_cnt != 0) begin
        n_dec_mism++;
        sb.fail("TC-GCM-1-DEC-NONE",
                $sformatf("未发期望 Tag 却出现 %0d 次比对脉冲（期望 0）", match_pulse_cnt));
      end
      else $display("[DEC] NONE : 无比对脉冲 PASS");
    end
    if (vec_only == "") begin
    $display("[TESTCASE] TC-GCM-1-DEC : %s (mismatch=%0d)", (n_dec_mism == 0) ? "PASS" : "FAIL", n_dec_mism);
    if (n_dec_mism == 0) n_tc_pass++;
    else begin n_tc_fail++; sb.report_first_fail(); end
    end
    end

    //----------------------------------------------------------------
    // TC-GCM-1-REJ：err=1 包不进 GHASH（ST_GH_REJ 吞至 TLAST）+ 恢复核对
    //----------------------------------------------------------------
    n_rej_mism = 0;
    if (vec_only != "") begin
      $display("[TESTCASE] TC-GCM-1-REJ : SKIP (VEC_ONLY 调试模式)");
    end
    else begin
    v = find_vec(p, "GCM-D03");
    if (v == null) sb.fail("TC-GCM-1-REJ", "GCM-D03 not found");
    else begin
      y_before    = o_y_acc;
      tag_cnt0    = tag_pulse_cnt;
      y_obs.delete();
      // err=1：数据内容随意（不进 GHASH），长度字段照给（REJ 仅吞流）
      send_packet(1, 1'b1, concat_q(v.aad, v.ct), v.aad_len, v.pt_len);
      repeat (20) @(negedge clk_data);
      if (tag_pulse_cnt != tag_cnt0) begin
        n_rej_mism++;
        sb.fail("TC-GCM-1-REJ", $sformatf("err 包产生了 %0d 个 o_tag_valid（期望 0）",
                                          tag_pulse_cnt - tag_cnt0));
      end
      if (y_obs.size() != 0) begin
        n_rej_mism++;
        sb.fail("TC-GCM-1-REJ", $sformatf("err 包期间 o_y_acc 变化 %0d 次（期望 0）", y_obs.size()));
      end
      if (o_y_acc !== y_before) begin
        n_rej_mism++;
        sb.fail("TC-GCM-1-REJ", "err 包后 o_y_acc 被污染");
      end
      // 恢复：同向量正常包全链核对（GHASH_Y + Tag）
      g_y_mism   = g_y_mism;   // 不动累计，恢复段单独统计
      begin
        int unsigned ym0, tm0;
        ym0 = g_y_mism;
        tm0 = g_tag_mism;
        run_vector(v, 1);
        if (g_y_mism != ym0 || g_tag_mism != tm0) begin
          n_rej_mism++;
          sb.fail("TC-GCM-1-REJ-RECOVERY", "拒收后正常包核对失败（恢复性受损）");
        end
      end
    end
    if (vec_only == "") begin
    $display("[TESTCASE] TC-GCM-1-REJ : %s (mismatch=%0d)", (n_rej_mism == 0) ? "PASS" : "FAIL", n_rej_mism);
    if (n_rej_mism == 0) n_tc_pass++;
    else begin n_tc_fail++; sb.report_first_fail(); end
    end
    end

    //----------------------------------------------------------------
    // TC-GCM-1-MX（第二轮 B 类·握手组合矩阵）：期望值全部沿用 golden 字段
    //（GHASH_Y/Tag 不因激励时序改变）；不新增自造期望。
    //   MX-1 气泡拍（adv=0）/MX-2 mask=0 空拍/MX-3 tlast 驻留（adv=0,tlast=1）
    //   MX-4 背靠背双包（首包尾不 bus_idle，第二包 SOP 紧随→ready 反压等待）
    //----------------------------------------------------------------
    if (vec_only != "") begin
      $display("[TESTCASE] TC-GCM-1-MX : SKIP (VEC_ONLY 调试模式)");
    end
    else begin
      int unsigned n_mx_mism, n0_m, n0_t, cmp0;
      golden_vec   vmx;
      n_mx_mism = 0;
      vmx = find_vec(p, "GCM-D09");        // 12 块长链=3 拍（气泡/空拍注入需要 n_beats>1）
      if (vmx == null) vmx = find_vec(p, "GCM-R001");
      if (vmx == null) sb.fail("TC-GCM-1-MX", "GCM-D09/R001 均不在 golden 文件中");
      else begin
        int unsigned msel[4];
        msel[0] = 1; msel[1] = 2; msel[2] = 4; msel[3] = 64;
        for (int m = 0; m < 4; m++) begin
          n0_m = g_y_mism; n0_t = g_tag_mism; cmp0 = g_y_cmp;
          run_vector(vmx, 2, msel[m]);           // mode 1/2/4/64 逐一注入（8 仅用于 MX-4 背靠背）
          if (g_y_mism != n0_m || g_tag_mism != n0_t || g_y_cmp == cmp0) begin
            n_mx_mism++;
            sb.fail($sformatf("TC-GCM-1-MX-%0d", m),
                    $sformatf("mode=0x%0x 比对失败或无比对点（y_mism+%0d tag_mism+%0d）",
                              msel[m], g_y_mism - n0_m, g_tag_mism - n0_t));
          end
          else
            $display("[TESTCASE] TC-GCM-1-MX-%0d : PASS (mode=0x%0x, 比对点+%0d)",
                     m, msel[m], g_y_cmp - cmp0);
        end

        // MX-5：多拍 err 包（进 ST_GH_REJ 吞至 TLAST）——单拍 err 走 BUG-M5-C 直回
        //   IDLE 臂，REJ 态组合需多拍 err 流。期望（ICD §5 E6/微架构 异常路径）：
        //   不出 Tag、o_y_acc 不变；err 数据内容不进 GHASH 无 golden 期望依赖。
        begin
          logic [BLK_W-1:0] yb5;
          yb5 = o_y_acc;
          tag_pulse_cnt = 0;
          y_obs.delete();
          // mode=34：err(32) + tlast 驻留(2)——REJ 态 tlast 拍 (0,1,1) 组合
          send_packet(1, 1'b1, concat_q(vmx.aad, vmx.ct), vmx.aad_len, vmx.pt_len, 34);
          repeat (20) @(negedge clk_data);
          if (tag_pulse_cnt != 0 || y_obs.size() != 0 || o_y_acc !== yb5) begin
            n_mx_mism++;
            sb.fail("TC-GCM-1-MX-5",
                    $sformatf("多拍 err 包：tag_pulse=%0d y_obs=%0d y 变化=%0b（期望 0/0/0）",
                              tag_pulse_cnt, y_obs.size(), o_y_acc !== yb5));
          end
          else $display("[TESTCASE] TC-GCM-1-MX-5 : PASS (多拍 err→REJ 吞流，无 Tag/Y 污染)");
        end

        // MX-4：背靠背双包（同向量连发 2 包、首包尾零间隙）——SOP 等待 ready 反压、
        //   tlast_r 残留拍；Tag 脉冲应为 2 且均=golden Tag；Y 观测应为 2 倍窗口序列
        begin
          byte_q_t     st;
          int          na, nc, ends[$];
          logic [BLK_W-1:0] j0s, yl, et;
          int unsigned tp0;
          st = concat_q(vmx.aad, vmx.ct);
          na = (vmx.aad_len + 15) / 16;
          nc = (vmx.pt_len + 15) / 16;
          ghash_window_ends(na, nc, ends);
          j0s = bytes_to_blk(vmx.ks, 0);
          yl  = y_entry(vmx.ghash_y, vmx.ghash_y_n - 1);
          et  = yl ^ j0s;
          y_obs.delete();
          h_write(2, bytes_to_blk(vmx.h, 0));
          j0_write(2, j0s);
          tag_pulse_cnt = 0;
          tp0 = tag_pulse_cnt;
          send_packet(2, 1'b0, st, vmx.aad_len, vmx.pt_len, 8);  // 尾不留隙
          send_packet(2, 1'b0, st, vmx.aad_len, vmx.pt_len, 0);
          // 等 2 个 Tag 脉冲（背靠背双包各出 1 个）
          begin
            int guard;
            guard = 0;
            while (tag_pulse_cnt < 2 && guard < 400) begin
              @(negedge clk_data);
              guard++;
            end
          end
          repeat (2) @(negedge clk_data);
          if (tag_pulse_cnt != 2 || tag_val_last !== et) begin
            n_mx_mism++;
            sb.fail("TC-GCM-1-MX-4",
                    $sformatf("背靠背双包 tag_pulse=%0d(期望2) last=%032x(期望%032x)",
                              tag_pulse_cnt - tp0, tag_val_last, et));
          end
          else $display("[TESTCASE] TC-GCM-1-MX-4 : PASS (背靠背双包 Tag=golden×2)");
        end
      end
      $display("[TESTCASE] TC-GCM-1-MX : %s (mismatch=%0d)",
               (n_mx_mism == 0) ? "PASS" : "FAIL", n_mx_mism);
      if (n_mx_mism == 0) n_tc_pass++;
      else begin n_tc_fail++; sb.report_first_fail(); end
    end

    //----------------------------------------------------------------
    // 汇总（§7.2 + §6 PASS 标记）
    //----------------------------------------------------------------
    $display("================================================================");
    $display("用例汇总：total=%0d PASS=%0d FAIL=%0d", n_tc_pass + n_tc_fail, n_tc_pass, n_tc_fail);
    $display("[GCM1] TC-GCM-1 判据：GHASH_Y/Tag 不一致数=%0d（判据=0；比对点=%0d）",
             g_y_mism + g_tag_mism, g_y_cmp);
    if (sb.err_cnt == 0 && !rev_pack) begin
      $display("ALL TESTS PASSED");
      $display("TB_RESULT: PASS");
    end
    else begin
      sb.report_first_fail();
      $display("TB_RESULT: FAIL (err=%0d rev_pack=%0d)", sb.err_cnt, rev_pack);
      $display("  hint: 比对失败先过 golden 版本指纹对账再判 RTL 缺陷（§2.3/§2.4）");
    end
    $display("================================================================");
    $finish;
  end

endmodule
