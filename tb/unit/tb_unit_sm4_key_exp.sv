//======================================================================
// tb/unit/tb_unit_sm4_key_exp.sv — M2 sm4_key_exp 单元测试平台（KAT + 双缓冲包边界）
// 状态：TC-ALG-2（轮密钥 32/32 KAT 比对）+ TC-KEY-1 M2 语义（双缓冲 bank 包边界生效）
// 依据：PROJECT_RULES §7（自检/期望值来源/回归）；doc/verification_matrix.md TC-ALG-2/TC-KEY-1；
//       doc/verification_plan_draft_v0.2.md §3（M2 sm4_key_exp 用例条目）；
//       doc/m2_sm4_key_exp_rtl_selfcheck.md §7（M2↔M3 会签）/§8（包边界生效语义〔②-6〕）；
//       tools/golden/vectors/sm4_block_kat_v0.txt（GB/T 32907-2016 附录 A.1：KEY/CT/RK 标准值）；
//       tools/golden/vectors/gcm_vectors_v0.txt（GCM-D05：第二把钥 KEY/RK 标准值，换钥用）。
// 红线（§7.3）：期望值只来自 golden/KAT 文件（KEY/RK/CT 均取文件字段），采样输出端口
//       o_rk_data/o_rk_valid 比对，禁止读 DUT 内部信号生成期望。
// 用例矩阵：
//   TC-ALG-2 : 写入 KAT 密钥（4 流各一次）→ 采样 o_rk_data 该流切片 RK[0..31] 逐个与
//              sm4_block_kat_v0.txt 标准 RK 比对；判据=不一致数 0（128 处全对）。
//   TC-KEY-1 : 换钥序列（M2 语义部分）：sid1 在途包（i_ctx_idle[1]=0）时换 GCM-D05 密钥，
//              EXPAND/COMMIT 等待期 o_rk_data 保持旧钥（在途包按旧钥〔②-6〕）；包边界
//              （i_ctx_idle[1] 释放）后整表原子切换为新钥；其余流切片不受影响。
// PASS 标记（§6）：ALL TESTS PASSED / TB_RESULT: PASS
// 编制：小孙（仿真验证）| 日期：2026-12-07
//======================================================================
`timescale 1ns / 1ps

module tb_unit_sm4_key_exp;

  import tb_utils_pkg::*;
  import golden_file_pkg::*;

  //--------------------------------------------------------------------
  // 常量（与 sm4_key_exp 默认参数一致）
  //--------------------------------------------------------------------
  localparam int STREAM_NUM = 4;
  localparam int RK_NUM     = 32;
  localparam int RK_W       = 32;
  localparam int KEY_W      = 128;
  localparam int TABLE_W    = RK_NUM * STREAM_NUM * RK_W;   // 4096b

  //--------------------------------------------------------------------
  // golden 文件（plusarg 可覆盖）
  //--------------------------------------------------------------------
  string kat_file;    // SM4-BLOCK-KAT（GB32907-A1/A2：KEY/PT/CT/RK）
  string gcm_file;    // SM4-GCM 向量（GCM-D05：换钥用 KEY/RK）
  string lock_file;   // GmSSL 版本锁定文件（D4 指纹对账）

  //--------------------------------------------------------------------
  // DUT 接口信号（M2 sm4_key_exp，接口契约见 rtl 头注释 + 自审 §7）
  //--------------------------------------------------------------------
  logic               clk_data;
  logic               rst_data_n;
  logic [1:0]         i_key_sid;
  logic [KEY_W-1:0]   i_key_data;
  logic               i_key_wr;
  logic               o_key_ack;
  logic [STREAM_NUM-1:0] i_ctx_idle;
  logic [TABLE_W-1:0] w_rk_data;
  logic [STREAM_NUM-1:0] w_rk_valid;
  logic               o_h_we;
  logic [KEY_W-1:0]   o_h_wdata;

  // DUT 实例（红线：不改 RTL、不读 DUT 内部信号）
  sm4_key_exp u_dut (
    .clk_data    (clk_data),
    .rst_data_n  (rst_data_n),
    .i_key_sid   (i_key_sid),
    .i_key_data  (i_key_data),
    .i_key_wr    (i_key_wr),
    .o_key_ack   (o_key_ack),
    .i_ctx_idle  (i_ctx_idle),
    .o_rk_data   (w_rk_data),
    .o_rk_valid  (w_rk_valid),
    .o_h_we      (o_h_we),
    .o_h_wdata   (o_h_wdata)
  );

  // 驱动信号初始化（防 X 传播进激励口）
  initial begin
    i_key_sid  = '0;
    i_key_data = '0;
    i_key_wr   = 1'b0;
    i_ctx_idle = {STREAM_NUM{1'b1}};   // 复位后默认全空闲
  end

  //--------------------------------------------------------------------
  // 时钟/复位（clk_data 200MHz；rst_data_n 异步低有效）
  //--------------------------------------------------------------------
  initial clk_data = 1'b0;
  always #2.5 clk_data = ~clk_data;

  initial begin
    rst_data_n = 1'b0;
    #100;
    rst_data_n = 1'b1;
  end

  //--------------------------------------------------------------------
  // 自检记分板（§7.2：PASS/FAIL + 错误计数 + 首个不匹配位置）
  //--------------------------------------------------------------------
  tb_scoreboard sb;
  int unsigned  n_tc_pass;
  int unsigned  n_tc_fail;

  //--------------------------------------------------------------------
  // golden 期望值装载（只读 golden 文件字段）
  //--------------------------------------------------------------------
  // KAT 记录扫描：golden_file_pkg.commit_kat 只校验不落库，本任务取出
  // want_id 记录的 KEY/PT/CT/RK 字段（期望值来源=sm4_block_kat_v0.txt）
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
        default: ;   // TYPE/SOURCE/STREAM/ITER 非本 TB 字段
      endcase
    end
    $fclose(fd);
    if (!got) sb.fail("kat_scan", {"KAT record not found: ", want_id});
  endtask

  // 16B 字节队列 → 128b（golden hex 大端：首字节在最高位）
  function automatic logic [KEY_W-1:0] bytes2blk(byte_q_t q);
    logic [KEY_W-1:0] r;
    int i;
    r = '0;
    for (i = 0; i < 16; i++) r = {r[119:0], q[i]};
    return r;
  endfunction

  // 按 ID 查 GCM golden 记录
  function automatic golden_vec find_vec(golden_parser p, string id);
    foreach (p.vecs[i])
      if (p.vecs[i].id == id) return p.vecs[i];
    return null;
  endfunction

  //--------------------------------------------------------------------
  // o_rk_data 切片访问（会签布局：[(k*STREAM_NUM+sid)*RK_W +: RK_W] = RK[k]）
  //--------------------------------------------------------------------
  function automatic logic [RK_W-1:0] rk_slice(input int sid, input int k);
    return w_rk_data[((k * STREAM_NUM + sid) * RK_W) +: RK_W];
  endfunction

  // 整表逐项比对（TC-ALG-2 判据：不一致数=0；失败打 ID+RK 序号+期望/实际）
  task automatic check_rk_table(input string tc, input int sid,
                                input logic [31:0] exp_rk[0:31],
                                ref int unsigned mism);
    logic [RK_W-1:0] act;
    for (int k = 0; k < RK_NUM; k++) begin
      act = rk_slice(sid, k);
      if (act !== exp_rk[k]) begin
        mism++;
        sb.fail(tc, $sformatf("sid=%0d RK[%0d] exp=%08x act=%08x", sid, k, exp_rk[k], act));
      end
    end
  endtask

  // 匹配计数（包边界原子性判读用）
  function automatic int count_match(input int sid, input logic [31:0] exp_rk[0:31]);
    int n;
    n = 0;
    for (int k = 0; k < RK_NUM; k++)
      if (rk_slice(sid, k) === exp_rk[k]) n++;
    return n;
  endfunction

  //--------------------------------------------------------------------
  // M2 装载握手驱动（C1：req 保持至 ack；ack=1 拍脉冲；negedge 驱动/采样）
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
      if (guard > 200) begin
        sb.fail("t_key_load", $sformatf("no o_key_ack for sid=%0d within 200 cycles", sid));
        break;
      end
    end
    i_key_wr = 1'b0;   // ack 后立即撤 req，防回 IDLE 后重复接受
  endtask

  // 首次装载后等 KEY_VALID（复位后 0→1）
  task automatic t_wait_rk_valid(input int sid);
    int guard;
    guard = 0;
    while (w_rk_valid[sid] !== 1'b1) begin
      @(negedge clk_data);
      guard++;
      if (guard > 200) begin
        sb.fail("t_wait_rk_valid", $sformatf("o_rk_valid[%0d] not set within 200 cycles", sid));
        return;
      end
    end
  endtask

  //--------------------------------------------------------------------
  // 主流程
  //--------------------------------------------------------------------
  initial begin
    golden_parser  p, pg;
    golden_vec     vd5;
    logic [KEY_W-1:0] kat_key, kat_pt, kat_ct;
    logic [31:0]      kat_rk[0:31];
    logic [KEY_W-1:0] d05_key;
    logic [31:0]      d05_rk[0:31];
    int unsigned mism_alg2, mism_key1;
    int unsigned m_sid;
    int          n_old, n_new;
    int          sid;

    sb        = new();
    n_tc_pass = 0;
    n_tc_fail = 0;

    if (!$value$plusargs("KAT_FILE=%s", kat_file))
      kat_file = "../tools/golden/vectors/sm4_block_kat_v0.txt";
    if (!$value$plusargs("GCM_FILE=%s", gcm_file))
      gcm_file = "../tools/golden/vectors/gcm_vectors_v0.txt";
    if (!$value$plusargs("LOCK_FILE=%s", lock_file))
      lock_file = "../tools/golden/gmssl.version.lock";

    $display("================================================================");
    $display("TB_UNIT_SM4_KEY_EXP：M2 密钥扩展 KAT（TC-ALG-2）+ 双缓冲包边界（TC-KEY-1 M2）");
    $display("  kat_file  = %s", kat_file);
    $display("  gcm_file  = %s", gcm_file);
    $display("  lock_file = %s", lock_file);
    $display("================================================================");

    //------------------------------------------------------------------
    // 0) golden 文件格式自检 + 版本指纹对账（D4；对账不过禁止判 RTL 缺陷）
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

    // KAT GB32907-A1（KEY/PT/CT/RK 标准值，GB/T 32907-2016 附录 A.1）
    kat_scan(kat_file, "GB32907-A1", kat_key, kat_pt, kat_ct, kat_rk);
    // GCM-D05（第二把钥：换钥语义用；KEY/RK 均为 golden 字段）
    vd5 = find_vec(pg, "GCM-D05");
    if (vd5 == null) begin
      sb.fail("TC-KEY-1", "GCM-D05 not found in gcm golden file");
      d05_key = '0;
      foreach (d05_rk[i]) d05_rk[i] = '0;
    end else begin
      d05_key = bytes2blk(vd5.key);
      foreach (d05_rk[i]) d05_rk[i] = vd5.rk[i];
    end
    $display("[GOLDEN] GB32907-A1 : KEY=%032x CT=%032x RK[0]=%08x RK[31]=%08x",
             kat_key, kat_ct, kat_rk[0], kat_rk[31]);
    $display("[GOLDEN] GCM-D05   : KEY=%032x RK[0]=%08x RK[31]=%08x（换钥新钥期望）",
             d05_key, d05_rk[0], d05_rk[31]);

    //------------------------------------------------------------------
    // 复位释放后开始
    //------------------------------------------------------------------
    wait (rst_data_n === 1'b1);
    @(negedge clk_data);

    //------------------------------------------------------------------
    // TC-ALG-2：KAT 密钥扩展 32 轮子密钥逐个比对（判据：不一致数=0）
    // 4 流各装载一次 GB32907-A1 KEY，采样 o_rk_data 该流切片 vs 标准 RK
    //------------------------------------------------------------------
    mism_alg2 = 0;
    sb.check(w_rk_valid === 4'b0, "TC-ALG-2", "o_rk_valid=0 after reset (KEY_VALID 语义)");
    for (sid = 0; sid < STREAM_NUM; sid++) begin
      m_sid = 0;
      t_key_load(2'(sid), kat_key);
      t_wait_rk_valid(sid);
      check_rk_table("TC-ALG-2", sid, kat_rk, m_sid);
      $display("[KAT] sid=%0d: RK match %0d/32（期望 32/32）", sid, 32 - m_sid);
      mism_alg2 += m_sid;
    end
    $display("[TESTCASE] TC-ALG-2 : %s (mismatch=%0d / 128 处比对)",
             (mism_alg2 == 0) ? "PASS" : "FAIL", mism_alg2);
    if (mism_alg2 == 0) n_tc_pass++;
    else begin n_tc_fail++; sb.report_first_fail(); end

    //------------------------------------------------------------------
    // TC-KEY-1（M2 语义部分）：双缓冲 bank 包边界生效〔②-6〕
    // 场景：sid1 在途包（i_ctx_idle[1]=0）→ 换 GCM-D05 密钥 →
    //   EXPAND(32 拍)+COMMIT 等待期 o_rk_data[sid1] 保持旧钥（在途包按旧钥）→
    //   释放包边界（i_ctx_idle[1]=1）→ 整表原子切换新钥 → 其余流切片不变
    //------------------------------------------------------------------
    mism_key1 = 0;
    sid       = 1;
    $display("[KEY1] 阶段1：sid1 在途包（i_ctx_idle[1]=0），换钥 GCM-D05 ...");
    i_ctx_idle = 4'b1101;                 // bit1=0：sid1 无包边界
    t_key_load(2'(sid), d05_key);
    // EXPAND 32 拍 + COMMIT 等待（idle=0 不得翻转）：持续比对旧钥
    for (int c = 0; c < 40; c++) begin
      @(negedge clk_data);
      check_rk_table("TC-KEY-1", sid, kat_rk, mism_key1);   // 在途包按旧钥
      if (c == 20) begin                                     // 其余流不受影响（抽样）
        check_rk_table("TC-KEY-1", 0, kat_rk, mism_key1);
        check_rk_table("TC-KEY-1", 2, kat_rk, mism_key1);
        check_rk_table("TC-KEY-1", 3, kat_rk, mism_key1);
      end
    end
    $display("[KEY1] 阶段2：包边界释放（i_ctx_idle[1]=1），bank 翻转生效 ...");
    @(negedge clk_data);
    i_ctx_idle = 4'b1111;
    // 观测点 1（翻转边界）：原子性——整表必须全旧或全新，禁止混合
    @(negedge clk_data);
    n_old = count_match(sid, kat_rk);
    n_new = count_match(sid, d05_rk);
    if (!((n_old == RK_NUM) || (n_new == RK_NUM))) begin
      mism_key1++;
      sb.fail("TC-KEY-1", $sformatf("bank flip not atomic: old-match=%0d new-match=%0d (expect 32/0 or 0/32)",
                                     n_old, n_new));
    end
    else if (n_old == RK_NUM) begin
      $display("[KEY1] 观测点1 仍为旧钥（契约 T+1 生效窗口内，允许）；观测点2 起须为新钥");
    end
    // 观测点 2/3：必须整表新钥，且稳定
    for (int c = 0; c < 2; c++) begin
      @(negedge clk_data);
      check_rk_table("TC-KEY-1", sid, d05_rk, mism_key1);
    end
    // 其余流保持旧钥（换钥只翻转目标流）
    check_rk_table("TC-KEY-1", 0, kat_rk, mism_key1);
    check_rk_table("TC-KEY-1", 2, kat_rk, mism_key1);
    check_rk_table("TC-KEY-1", 3, kat_rk, mism_key1);
    sb.check(w_rk_valid === 4'b1111, "TC-KEY-1", "o_rk_valid all set after re-key");
    $display("[TESTCASE] TC-KEY-1 : %s (mismatch=%0d)",
             (mism_key1 == 0) ? "PASS" : "FAIL", mism_key1);
    if (mism_key1 == 0) n_tc_pass++;
    else begin n_tc_fail++; sb.report_first_fail(); end

    //------------------------------------------------------------------
    // 汇总（§7.2 + §6 PASS 标记）
    //------------------------------------------------------------------
    $display("================================================================");
    $display("用例汇总：total=%0d PASS=%0d FAIL=%0d", n_tc_pass + n_tc_fail, n_tc_pass, n_tc_fail);
    $display("[KAT] TC-ALG-2  : RK 不一致数=%0d（判据=0）", mism_alg2);
    $display("[KEY1] TC-KEY-1 : 不一致数=%0d（判据=0）", mism_key1);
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
