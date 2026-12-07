//======================================================================
// tb/unit/tb_unit_sm4_enc_core.sv — M2 sm4_key_exp + M3 sm4_enc_core 联合链单元测试平台
// 状态：TC-ALG-1（SM4 已知答案向量：密钥→RK→单块加密，CT 逐字节一致）
// 依据：PROJECT_RULES §7；doc/verification_matrix.md TC-ALG-1 判据（不一致向量数=0）；
//       doc/verification_plan_draft_v0.2.md §3（M3 sm4_enc_core 用例条目）；
//       rtl/sm4_enc_core/sm4_enc_core.sv 头注释（装载通道/读出缓存契约〔D-2026-12-07-7〕、
//       33 拍流水/字序反转）；
//       doc/m2_sm4_key_exp_rtl_selfcheck.md §7（M2↔M3 会签表 + 装载时序契约 T-L1~T-L7）；
//       tools/golden/vectors/sm4_block_kat_v0.txt（GB/T 32907-2016 附录 A.1 KEY/PT/CT）；
//       tools/golden/vectors/gcm_vectors_v0.txt + expected_file_format.md §3.1
//       （KS 第 1 块 = E_K(inc32^1(J0)) = E_K({IV,32'd2})，作第二把钥的单块加密期望）。
// 红线（§7.3）：期望值只来自 golden/KAT 文件；采样输出端口 o_enc_blocks 比对，
//       禁止读 DUT 内部信号生成期望。
// 用例矩阵：
//   TC-ALG-1A：M2→M3 联合链 KAT A.1——4 流（N=4 各流抽测）× 4 lane 单块加密，
//              CT 与 KAT CT 逐字节一致（16 处）；
//   TC-ALG-1B：跨流 key-mux 抽测——sid1 换 GCM-D05 密钥后与 KAT 密钥流交错送拍，
//              sid1 期望 CT=KS 第 1 块（{IV,32'd2} 加密值），sid0/2/3 期望 KAT CT。
// 结构（D-2026-12-07-7 改后）：M2 供**装载通道**（o_rk_load_{valid,sid,bank,addr,data} +
//       i_rk_load_ready，M3 真实装载侧握手）+ o_rk_bank_sel→i_rk_bank_sel（读选通不打拍
//       〔T-L3〕）；M3 读出缓存为 RTL 内实体。换钥生效=o_rk_bank_sel 翻转（EXPAND→LOAD
//       32 字→COMMIT〔T-L7〕），t_wait_bank_flip 端口观测锚定；
//       i_ctx_idle 恒空闲（装载即生效）；J0 注入口不驱动（i_j0_valid=0，M5/M6 范围）。
// PASS 标记（§6）：ALL TESTS PASSED / TB_RESULT: PASS
// 编制：小孙（仿真验证）| 日期：2026-12-07
//======================================================================
`timescale 1ns / 1ps

module tb_unit_sm4_enc_core;

  import tb_utils_pkg::*;
  import golden_file_pkg::*;

  //--------------------------------------------------------------------
  // 常量（与 M2/M3 默认参数一致）
  //--------------------------------------------------------------------
  localparam int STREAM_NUM = 4;
  localparam int RK_NUM     = 32;
  localparam int RK_W       = 32;
  localparam int KEY_W      = 128;
  localparam int BLK_W      = 128;

  //--------------------------------------------------------------------
  // golden 文件（plusarg 可覆盖）
  //--------------------------------------------------------------------
  string kat_file;
  string gcm_file;
  string lock_file;

  //--------------------------------------------------------------------
  // 时钟/复位
  //--------------------------------------------------------------------
  logic clk_data;
  logic rst_data_n;

  //--------------------------------------------------------------------
  // M2 sm4_key_exp 接口
  //--------------------------------------------------------------------
  logic [1:0]            i_key_sid;
  logic [KEY_W-1:0]      i_key_data;
  logic                  i_key_wr;
  logic                  o_key_ack;
  logic [STREAM_NUM-1:0] i_ctx_idle;
  // 装载通道 + 活跃 bank 号（M2→M3 会签接口〔D-2026-12-07-7〕）
  logic                  w_rk_load_valid;
  logic [1:0]            w_rk_load_sid;
  logic                  w_rk_load_bank;
  logic [4:0]            w_rk_load_addr;
  logic [RK_W-1:0]       w_rk_load_data;
  logic                  w_rk_load_ready;
  logic [STREAM_NUM-1:0] w_rk_bank_sel;
  logic [STREAM_NUM-1:0] w_rk_valid;
  logic                  o_h_we;
  logic [KEY_W-1:0]      o_h_wdata;

  // M2 实例（供 M3 轮密钥：装载通道 + bank_sel；红线：不改 RTL）
  sm4_key_exp u_key_exp (
    .clk_data    (clk_data),
    .rst_data_n  (rst_data_n),
    .i_key_sid   (i_key_sid),
    .i_key_data  (i_key_data),
    .i_key_wr    (i_key_wr),
    .o_key_ack   (o_key_ack),
    .i_ctx_idle  (i_ctx_idle),
    .o_rk_load_valid (w_rk_load_valid),
    .o_rk_load_sid   (w_rk_load_sid),
    .o_rk_load_bank  (w_rk_load_bank),
    .o_rk_load_addr  (w_rk_load_addr),
    .o_rk_load_data  (w_rk_load_data),
    .i_rk_load_ready (w_rk_load_ready),
    .o_rk_bank_sel   (w_rk_bank_sel),
    .o_rk_valid  (w_rk_valid),
    .o_h_we      (o_h_we),
    .o_h_wdata   (o_h_wdata)
  );

  //--------------------------------------------------------------------
  // M3 sm4_enc_core 接口
  //--------------------------------------------------------------------
  logic                  i_blk_adv;
  logic [4*BLK_W-1:0]    i_blk_data;
  logic [3:0]            i_blk_valid;
  logic [1:0]            i_sid;
  logic [BLK_W-1:0]      i_j0_data;
  logic                  i_j0_valid;
  logic [1:0]            i_j0_sid;
  logic [4*BLK_W-1:0]    o_enc_blocks;
  logic [3:0]            o_enc_valid;
  logic                  o_blk_valid;
  logic [1:0]            o_sid;
  logic [BLK_W-1:0]      o_j0_enc;
  logic                  o_j0_valid;
  logic [1:0]            o_j0_sid;

  // M3 实例（装载通道/bank_sel 与 M2 会签逐信号直连〔D-2026-12-07-7〕；M3 读出缓存为 RTL 内实体）
  sm4_enc_core u_enc_core (
    .clk_data     (clk_data),
    .rst_data_n   (rst_data_n),
    .i_rk_load_valid (w_rk_load_valid),
    .i_rk_load_sid   (w_rk_load_sid),
    .i_rk_load_bank  (w_rk_load_bank),
    .i_rk_load_addr  (w_rk_load_addr),
    .i_rk_load_data  (w_rk_load_data),
    .o_rk_load_ready (w_rk_load_ready),
    .i_rk_bank_sel   (w_rk_bank_sel),
    .i_blk_adv    (i_blk_adv),
    .i_blk_data   (i_blk_data),
    .i_blk_valid  (i_blk_valid),
    .i_sid        (i_sid),
    .i_j0_data    (i_j0_data),
    .i_j0_valid   (i_j0_valid),
    .i_j0_sid     (i_j0_sid),
    .o_enc_blocks (o_enc_blocks),
    .o_enc_valid  (o_enc_valid),
    .o_blk_valid  (o_blk_valid),
    .o_sid        (o_sid),
    .o_j0_enc     (o_j0_enc),
    .o_j0_valid   (o_j0_valid),
    .o_j0_sid     (o_j0_sid)
  );

  // 驱动信号初始化
  initial begin
    i_key_sid  = '0;
    i_key_data = '0;
    i_key_wr   = 1'b0;
    i_ctx_idle = {STREAM_NUM{1'b1}};   // 本 TB 全空闲：装载即 commit
    i_blk_adv  = 1'b0;
    i_blk_data = '0;
    i_blk_valid = 4'h0;
    i_sid      = '0;
    i_j0_data  = '0;
    i_j0_valid = 1'b0;
    i_j0_sid   = '0;
  end

  //--------------------------------------------------------------------
  // 时钟/复位（clk_data 200MHz）
  //--------------------------------------------------------------------
  initial clk_data = 1'b0;
  always #2.5 clk_data = ~clk_data;

  initial begin
    rst_data_n = 1'b0;
    #100;
    rst_data_n = 1'b1;
  end

  //--------------------------------------------------------------------
  // 自检记分板
  //--------------------------------------------------------------------
  tb_scoreboard sb;
  int unsigned  n_tc_pass;
  int unsigned  n_tc_fail;
  int unsigned  mism_mon;     // 输出监视器不一致计数

  //--------------------------------------------------------------------
  // 期望队列 + 输出监视器（期望值全部来自 golden 字段；按流水顺序逐拍比对）
  //--------------------------------------------------------------------
  typedef struct {
    string         tag;
    logic [1:0]    sid;
    logic [3:0]    mask;
    logic [BLK_W-1:0] exp [0:3];
    int unsigned   cyc_in;
  } exp_beat_t;

  exp_beat_t exp_q[$];
  int unsigned cyc;

  always @(posedge clk_data) cyc++;

  // 输出监视：o_blk_valid 拍弹出期望比对（o_enc_blocks[lane*128 +: 128]=块 lane）
  always @(negedge clk_data) begin
    if (rst_data_n === 1'b1) begin
      if (o_blk_valid === 1'b1) begin
        exp_beat_t e;
        if (exp_q.size() == 0) begin
          mism_mon++;
          sb.fail("M3_MON", $sformatf("unexpected o_blk_valid (sid=%0d valid=%b) with empty expectation queue",
                                       o_sid, o_enc_valid));
        end
        else begin
          e = exp_q.pop_front();
          if (o_sid !== e.sid) begin
            mism_mon++;
            sb.fail(e.tag, $sformatf("o_sid exp=%0d act=%0d", e.sid, o_sid));
          end
          if (o_enc_valid !== e.mask) begin
            mism_mon++;
            sb.fail(e.tag, $sformatf("o_enc_valid exp=%b act=%b", e.mask, o_enc_valid));
          end
          for (int lane = 0; lane < 4; lane++) begin
            if (e.mask[lane] && (o_enc_blocks[lane*BLK_W +: BLK_W] !== e.exp[lane])) begin
              mism_mon++;
              sb.fail(e.tag, $sformatf("lane%0d CT exp=%032x act=%032x",
                                       lane, e.exp[lane], o_enc_blocks[lane*BLK_W +: BLK_W]));
            end
          end
          $display("[LAT] %s : sid=%0d mask=%b latency=%0d cycles (契约 33)",
                   e.tag, e.sid, e.mask, cyc - e.cyc_in);
        end
      end
      if (o_j0_valid === 1'b1) begin
        mism_mon++;
        sb.fail("M3_MON", "unexpected o_j0_valid (本 TB 未注入 J0)");
      end
    end
  end

  // 期望入队（送拍前登记）
  task automatic push_exp(input string tag, input logic [1:0] sid, input logic [3:0] mask,
                          input logic [BLK_W-1:0] e0, input logic [BLK_W-1:0] e1,
                          input logic [BLK_W-1:0] e2, input logic [BLK_W-1:0] e3);
    exp_beat_t e;
    e.tag    = tag;
    e.sid    = sid;
    e.mask   = mask;
    e.exp[0] = e0; e.exp[1] = e1; e.exp[2] = e2; e.exp[3] = e3;
    e.cyc_in = cyc;
    exp_q.push_back(e);
  endtask

  //--------------------------------------------------------------------
  // M2 装载握手（C1：req 保持至 ack；ack=1 拍脉冲）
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
      if (guard > 1024) begin  // 守卫 200→1024〔T-L7 换钥全程实测 579 拍+裕量；排队换钥时 ack 可等在途全程〕
        sb.fail("t_key_load", $sformatf("no o_key_ack for sid=%0d within 1024 cycles", sid));
        break;
      end
    end
    i_key_wr = 1'b0;
  endtask

  task automatic t_wait_rk_valid(input int sid);
    int guard;
    guard = 0;
    while (w_rk_valid[sid] !== 1'b1) begin
      @(negedge clk_data);
      guard++;
      if (guard > 1024) begin  // 守卫 200→1024〔T-L7 换钥全程=EXPAND→H_CALC→LOAD→COMMIT 含 512 拍固定等待，实测 579 拍+裕量〕
        sb.fail("t_wait_rk_valid", $sformatf("o_rk_valid[%0d] not set within 1024 cycles", sid));
        return;
      end
    end
  endtask

  // 换钥生效等待（T-L3/T-L7 锚定）：换钥全程=EXPAND→LOAD 32 字→COMMIT，
  // 端口观测=o_rk_bank_sel[sid] 翻转（翻转即新钥可读〔T-L3〕）
  task automatic t_wait_bank_flip(input int sid);
    logic old_sel;
    int   guard;
    old_sel = w_rk_bank_sel[sid];
    guard   = 0;
    while (w_rk_bank_sel[sid] === old_sel) begin
      @(negedge clk_data);
      guard++;
      if (guard > 1024) begin  // 守卫 200→1024〔T-L7 换钥全程=EXPAND→H_CALC→LOAD→COMMIT 含 512 拍固定等待，实测 579 拍+裕量〕
        sb.fail("t_wait_bank_flip",
                $sformatf("o_rk_bank_sel[%0d] no flip within 1024 cycles (T-L7 换钥全程)", sid));
        return;
      end
    end
    $display("[REKEY] sid%0d bank_sel %b->%b（换钥全程 %0d 拍，EXPAND→LOAD 32 字→COMMIT〔T-L7〕）",
             sid, old_sel, w_rk_bank_sel[sid], guard);
  endtask

  //--------------------------------------------------------------------
  // M3 数据拍驱动（1 拍 = 4 块；i_blk_data[0*128 +: 128]=块 0）
  //--------------------------------------------------------------------
  task automatic t_send_beat(input logic [1:0] sid, input logic [3:0] mask,
                             input logic [BLK_W-1:0] b0, input logic [BLK_W-1:0] b1,
                             input logic [BLK_W-1:0] b2, input logic [BLK_W-1:0] b3);
    @(negedge clk_data);
    i_blk_adv   = 1'b1;
    i_sid       = sid;
    i_blk_valid = mask;
    i_blk_data  = {b3, b2, b1, b0};
    @(negedge clk_data);
    i_blk_adv   = 1'b0;
    i_blk_valid = 4'h0;
    i_blk_data  = '0;
  endtask

  //--------------------------------------------------------------------
  // golden 期望值装载
  //--------------------------------------------------------------------
  task automatic kat_scan(input string path, input string want_id,
                          output logic [KEY_W-1:0] o_key,
                          output logic [KEY_W-1:0] o_pt,
                          output logic [KEY_W-1:0] o_ct,
                          output logic [31:0]      o_rk[0:31]);
    int           fd, ci;
    string        line, nm, vl;
    string        words[$];
    string        cur_id;
    logic [KEY_W-1:0] t_key, t_pt, t_ct;
    logic [31:0]      t_rk[0:31];
    bit           in_rec, got;
    o_key = '0; o_pt = '0; o_ct = '0;
    foreach (o_rk[i]) o_rk[i] = '0;
    t_key = '0; t_pt = '0; t_ct = '0;
    foreach (t_rk[i]) t_rk[i] = '0;
    in_rec = 0; got = 0; cur_id = "";
    fd = $fopen(path, "r");
    if (fd == 0) begin
      sb.fail("kat_scan", {"cannot open golden KAT file ", path});
      return;
    end
    while (fget_line(fd, line)) begin
      if (line.len() == 0) continue;
      if (line == "[VECTOR]") begin
        in_rec = 1; cur_id = "";
        t_key = '0; t_pt = '0; t_ct = '0;
        foreach (t_rk[i]) t_rk[i] = '0;
        continue;
      end
      if (line == "[END]") begin
        if (in_rec && cur_id == want_id && !got) begin
          o_key = t_key; o_pt = t_pt; o_ct = t_ct;
          foreach (t_rk[i]) o_rk[i] = t_rk[i];
          got = 1;
        end
        in_rec = 0;
        continue;
      end
      if (!in_rec) continue;
      if (line.substr(0, 0) == "#") continue;
      ci = str_find_byte(line, ":");
      if (ci <= 0) continue;
      nm = strip(line.substr(0, ci - 1));
      vl = strip(line.substr(ci + 1, line.len() - 1));
      case (nm)
        "ID":  cur_id = vl;
        "KEY": if ($sscanf(vl, "%h", t_key) != 1) sb.fail("kat_scan", {"bad KEY hex: ", vl});
        "PT":  if ($sscanf(vl, "%h", t_pt)  != 1) sb.fail("kat_scan", {"bad PT hex: ", vl});
        "CT":  if ($sscanf(vl, "%h", t_ct)  != 1) sb.fail("kat_scan", {"bad CT hex: ", vl});
        "RK": begin
          split_ws(vl, words);
          if (words.size() != 32)
            sb.fail("kat_scan", $sformatf("%s.RK: expect 32 words, got %0d", cur_id, words.size()));
          else
            foreach (words[i])
              if ($sscanf(words[i], "%h", t_rk[i]) != 1)
                sb.fail("kat_scan", {"bad RK word: ", words[i]});
        end
        default: ;
      endcase
    end
    $fclose(fd);
    if (!got) sb.fail("kat_scan", {"KAT record not found: ", want_id});
  endtask

  function automatic logic [KEY_W-1:0] bytes2blk(byte_q_t q);
    logic [KEY_W-1:0] r;
    int i;
    r = '0;
    for (i = 0; i < 16; i++) r = {r[119:0], q[i]};
    return r;
  endfunction

  function automatic golden_vec find_vec(golden_parser p, string id);
    foreach (p.vecs[i])
      if (p.vecs[i].id == id) return p.vecs[i];
    return null;
  endfunction

  //--------------------------------------------------------------------
  // 主流程
  //--------------------------------------------------------------------
  initial begin
    golden_parser     p, pg;
    golden_vec        vd5;
    logic [KEY_W-1:0] kat_key, kat_pt, kat_ct;
    logic [31:0]      kat_rk[0:31];
    logic [KEY_W-1:0] d05_key;
    logic [KEY_W-1:0] d05_pt2, d05_ks1;
    logic [95:0]      d05_iv;
    int unsigned      n1a, n1b;
    int               sid;

    sb        = new();
    n_tc_pass = 0;
    n_tc_fail = 0;
    mism_mon  = 0;
    cyc       = 0;

    if (!$value$plusargs("KAT_FILE=%s", kat_file))
      kat_file = "../tools/golden/vectors/sm4_block_kat_v0.txt";
    if (!$value$plusargs("GCM_FILE=%s", gcm_file))
      gcm_file = "../tools/golden/vectors/gcm_vectors_v0.txt";
    if (!$value$plusargs("LOCK_FILE=%s", lock_file))
      lock_file = "../tools/golden/gmssl.version.lock";

    $display("================================================================");
    $display("TB_UNIT_SM4_ENC_CORE：M2+M3 联合链 SM4 已知答案（TC-ALG-1）");
    $display("  kat_file  = %s", kat_file);
    $display("  gcm_file  = %s", gcm_file);
    $display("  lock_file = %s", lock_file);
    $display("================================================================");

    //------------------------------------------------------------------
    // 0) golden 文件格式自检 + 版本指纹对账（D4，§2.3）
    //------------------------------------------------------------------
    p = new(sb);
    p.parse_file(kat_file);
    p.check_fingerprint(lock_file);
    pg = new(sb);
    pg.parse_file(gcm_file);
    if (sb.err_cnt != 0) begin
      $display("[GOLDEN] golden 文件自检失败（err=%0d），期望值不可信，终止比对（§2.3）", sb.err_cnt);
      sb.report_first_fail();
      $display("TB_RESULT: FAIL (err=%0d)", sb.err_cnt);
      $finish;
    end

    kat_scan(kat_file, "GB32907-A1", kat_key, kat_pt, kat_ct, kat_rk);
    vd5 = find_vec(pg, "GCM-D05");
    if (vd5 == null) begin
      sb.fail("TC-ALG-1B", "GCM-D05 not found in gcm golden file");
      d05_key = '0; d05_iv = '0; d05_pt2 = '0; d05_ks1 = '0;
    end
    else begin
      d05_key = bytes2blk(vd5.key);
      for (int i = 0; i < 12; i++) d05_iv = {d05_iv[87:0], vd5.iv[i]};
      d05_pt2 = {d05_iv, 32'h0000_0002};   // inc32^1(J0) = {IV, 32'd2}（格式 §3.1）
      // KS 第 1 块 = E_K(inc32^1(J0))：作 GCM-D05 密钥单块加密期望
      d05_ks1 = '0;
      for (int i = 0; i < 16; i++) d05_ks1 = {d05_ks1[119:0], vd5.ks[i]};
    end
    $display("[GOLDEN] GB32907-A1 : KEY=%032x PT=%032x CT=%032x", kat_key, kat_pt, kat_ct);
    $display("[GOLDEN] GCM-D05   : KEY=%032x PT'={IV,2}=%032x CT'=KS1=%032x",
             d05_key, d05_pt2, d05_ks1);

    //------------------------------------------------------------------
    // 复位释放后开始
    //------------------------------------------------------------------
    wait (rst_data_n === 1'b1);
    @(negedge clk_data);

    //------------------------------------------------------------------
    // TC-ALG-1A：KAT A.1 联合链（4 流 × 4 lane，CT 逐字节一致）
    //   4 流装载 KAT KEY → 每流送 1 拍 4 lane PT → 期望 16 处 CT
    //------------------------------------------------------------------
    n1a = mism_mon;
    for (sid = 0; sid < STREAM_NUM; sid++) begin
      t_key_load(2'(sid), kat_key);
      t_wait_rk_valid(sid);
    end
    $display("[ALG1A] 4 流密钥装载完成（o_rk_valid=4'b1111），送 4 拍（sid0..sid3）...");
    for (sid = 0; sid < STREAM_NUM; sid++) begin
      push_exp($sformatf("TC-ALG-1A-sid%0d", sid), 2'(sid), 4'hF,
               kat_ct, kat_ct, kat_ct, kat_ct);
      t_send_beat(2'(sid), 4'hF, kat_pt, kat_pt, kat_pt, kat_pt);
    end
    repeat (40) @(negedge clk_data);   // 流水排空（33 拍 + 余量）
    if (exp_q.size() != 0) begin
      mism_mon++;
      sb.fail("TC-ALG-1A", $sformatf("%0d expected beats never appeared on output", exp_q.size()));
      exp_q.delete();
    end
    n1a = mism_mon - n1a;
    $display("[TESTCASE] TC-ALG-1A : %s (mismatch=%0d / 16 处 CT)",
             (n1a == 0) ? "PASS" : "FAIL", n1a);
    if (n1a == 0) n_tc_pass++;
    else begin n_tc_fail++; sb.report_first_fail(); end

    //------------------------------------------------------------------
    // TC-ALG-1B：跨流 key-mux 抽测（sid1 换 GCM-D05 密钥，交错送拍）
    //   拍序 sid0(KAT) → sid1(D05) → sid2(KAT) → sid3(KAT) → sid1(D05)：
    //   同一拍只能一个 sid，key-mux 按流转 sid 逐级选通轮密钥；
    //   sid1 期望 CT' = KS 第 1 块（golden KS 字段），sid0/2/3 期望 KAT CT。
    //------------------------------------------------------------------
    n1b = mism_mon;
    $display("[ALG1B] sid1 换钥 GCM-D05（i_ctx_idle 恒空闲→包边界即生效）...");
    t_key_load(2'd1, d05_key);
    t_wait_bank_flip(1);                // EXPAND→LOAD 32 字→COMMIT〔T-L7〕；bank_sel 翻转=新钥生效〔T-L3〕
    @(negedge clk_data);                // T+1 生效窗口后送拍（新包按新钥〔②-6〕）
    push_exp("TC-ALG-1B-sid0", 2'd0, 4'hF, kat_ct,  kat_ct,  kat_ct,  kat_ct);
    t_send_beat(2'd0, 4'hF, kat_pt, kat_pt, kat_pt, kat_pt);
    push_exp("TC-ALG-1B-sid1a", 2'd1, 4'hF, d05_ks1, d05_ks1, d05_ks1, d05_ks1);
    t_send_beat(2'd1, 4'hF, d05_pt2, d05_pt2, d05_pt2, d05_pt2);
    push_exp("TC-ALG-1B-sid2", 2'd2, 4'hF, kat_ct,  kat_ct,  kat_ct,  kat_ct);
    t_send_beat(2'd2, 4'hF, kat_pt, kat_pt, kat_pt, kat_pt);
    push_exp("TC-ALG-1B-sid3", 2'd3, 4'hF, kat_ct,  kat_ct,  kat_ct,  kat_ct);
    t_send_beat(2'd3, 4'hF, kat_pt, kat_pt, kat_pt, kat_pt);
    push_exp("TC-ALG-1B-sid1b", 2'd1, 4'hF, d05_ks1, d05_ks1, d05_ks1, d05_ks1);
    t_send_beat(2'd1, 4'hF, d05_pt2, d05_pt2, d05_pt2, d05_pt2);
    repeat (40) @(negedge clk_data);
    if (exp_q.size() != 0) begin
      mism_mon++;
      sb.fail("TC-ALG-1B", $sformatf("%0d expected beats never appeared on output", exp_q.size()));
      exp_q.delete();
    end
    n1b = mism_mon - n1b;
    $display("[TESTCASE] TC-ALG-1B : %s (mismatch=%0d / 20 处 CT)",
             (n1b == 0) ? "PASS" : "FAIL", n1b);
    if (n1b == 0) n_tc_pass++;
    else begin n_tc_fail++; sb.report_first_fail(); end

    //------------------------------------------------------------------
    // 汇总（§7.2 + §6 PASS 标记）
    //------------------------------------------------------------------
    $display("================================================================");
    $display("用例汇总：total=%0d PASS=%0d FAIL=%0d", n_tc_pass + n_tc_fail, n_tc_pass, n_tc_fail);
    $display("[ALG1] TC-ALG-1 : CT 不一致数=%0d（判据=0）", mism_mon);
    if (sb.err_cnt == 0) begin
      $display("ALL TESTS PASSED");
      $display("TB_RESULT: PASS");
    end else begin
      sb.report_first_fail();
      $display("TB_RESULT: FAIL (err=%0d)", sb.err_cnt);
      $display("  hint: 比对失败先过 golden 版本指纹对账再判 RTL 缺陷（§2.3/§2.4）");
    end
    $display("================================================================");
    $finish;
  end

endmodule
