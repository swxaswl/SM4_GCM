//======================================================================
// tb/unit/tb_unit_gcm_ctr.sv — M4 gcm_ctr 单元测试平台骨架
// 状态：golden 解析自测 + M4 gcm_ctr DUT 联调冒烟（TC-INFR-1，INFRA-1）
// 依据：PROJECT_RULES §7（自检/期望值来源/回归）；doc/verification_plan_draft_v0.2.md §2.4
//       doc/m4_gcm_ctr_rtl_selfcheck.md（M4 时序契约：i_iv_wr 单拍含 IV_RELOAD、
//       i_pkt_start 仅 IDLE 采样、i_blk_adv 仅 RUN 有效、o_ctr_blocks 1 拍 J0 登记延迟）
// 红线（§7.3）：期望值只来自 golden 文件与独立参考模型，禁止读 DUT 内部信号生成期望。
// PASS 标记（§6）：ALL TESTS PASSED / TB_RESULT: PASS
// 编制：小孙（仿真验证）| 日期：2026-12-07
//======================================================================
`timescale 1ns / 1ps

module tb_unit_gcm_ctr;

  import tb_utils_pkg::*;
  import golden_file_pkg::*;

  //--------------------------------------------------------------------
  // 公共激励参数（plusarg 可覆盖）
  //--------------------------------------------------------------------
  string golden_file;   // golden 期望文件
  string lock_file;     // GmSSL 版本锁定文件（指纹对账）

  //--------------------------------------------------------------------
  // DUT 接口信号（M4 gcm_ctr，ICD 见 rtl/gcm_ctr/gcm_ctr.sv 头注释）
  //--------------------------------------------------------------------
  logic clk_data;   // 数据域 200MHz
  logic clk_cfg;    // 配置域 100MHz
  logic rst_data_n; // 异步低有效、同步释放
  logic rst_cfg_n;

  logic [1:0]   i_iv_sid;
  logic [95:0]  i_iv_init;
  logic         i_iv_wr;            // 单拍写脉冲（含 IV_RELOAD 语义）
  logic         i_pkt_start;
  logic [1:0]   i_sid;
  logic [35:0]  i_payload_blocks;   // 载荷块数（含尾块）
  logic         i_blk_adv;
  logic         i_blk_last;
  logic [127:0] o_j0;
  logic         o_j0_valid;
  logic [511:0] o_ctr_blocks;
  logic [3:0]   o_ctr_valid;
  logic [1:0]   o_sid;
  logic         o_err_len_overflow;

  // DUT 实例（M4，冻结基线；红线：不改 RTL、TB 不读 DUT 内部信号）
  gcm_ctr u_dut (
    .clk_data          (clk_data),
    .rst_data_n        (rst_data_n),
    .i_iv_sid          (i_iv_sid),
    .i_iv_init         (i_iv_init),
    .i_iv_wr           (i_iv_wr),
    .i_pkt_start       (i_pkt_start),
    .i_sid             (i_sid),
    .i_payload_blocks  (i_payload_blocks),
    .i_blk_adv         (i_blk_adv),
    .i_blk_last        (i_blk_last),
    .o_j0              (o_j0),
    .o_j0_valid        (o_j0_valid),
    .o_ctr_blocks      (o_ctr_blocks),
    .o_ctr_valid       (o_ctr_valid),
    .o_sid             (o_sid),
    .o_err_len_overflow(o_err_len_overflow)
  );

  // 驱动信号初始化（防 X 传播进激励口）
  initial begin
    i_iv_sid = '0; i_iv_init = '0; i_iv_wr = 1'b0;
    i_pkt_start = 1'b0; i_sid = '0; i_payload_blocks = '0;
    i_blk_adv = 1'b0; i_blk_last = 1'b0;
  end

  //--------------------------------------------------------------------
  // 时钟/复位占位
  //--------------------------------------------------------------------
  initial clk_data = 1'b0;
  initial clk_cfg  = 1'b0;
  always #2.5 clk_data = ~clk_data;   // 200MHz
  always #5.0 clk_cfg  = ~clk_cfg;    // 100MHz

  initial begin
    rst_data_n = 1'b0;
    rst_cfg_n  = 1'b0;
    #100;
    rst_data_n = 1'b1;
    rst_cfg_n  = 1'b1;
  end

  //--------------------------------------------------------------------
  // 自检记分板（§7.2：PASS/FAIL + 错误计数 + 首个不匹配位置）
  //--------------------------------------------------------------------
  tb_scoreboard sb;

  int unsigned n_tc_pass;
  int unsigned n_tc_fail;

  //--------------------------------------------------------------------
  // 用例级判定辅助（§7.2）
  //--------------------------------------------------------------------
  function automatic void tc_verdict(string tc, tb_scoreboard tsb);
    if (tsb.err_cnt == 0) begin
      n_tc_pass++;
      $display("[TESTCASE] %s : PASS (err=0)", tc);
    end else begin
      n_tc_fail++;
      $display("[TESTCASE] %s : FAIL (err=%0d)", tc, tsb.err_cnt);
      tsb.report_first_fail();
    end
  endfunction

  // 负测试判定：期望解析器必须报错（防御项生效）
  function automatic void tc_verdict_neg(string tc, tb_scoreboard tsb, string pat);
    if (tsb.saw(pat)) begin
      n_tc_pass++;
      $display("[TESTCASE] %s : PASS (err=%0d, expect-error '%s' detected)", tc, tsb.err_cnt, pat);
    end else begin
      n_tc_fail++;
      sb.fail(tc, {"parser missed expected error pattern: ", pat});
      $display("[TESTCASE] %s : FAIL (expected error '%s' NOT detected)", tc, pat);
    end
  endfunction

  //--------------------------------------------------------------------
  // 冒烟比对计数（TC-INFR-1 验收指标：冒烟比对不一致数）
  //--------------------------------------------------------------------
  int unsigned smoke_mismatch;

  // golden 期望辅助：IV 字节序（golden hex 大端）→ 96b
  function automatic logic [95:0] bytes2iv(byte_q_t q);
    logic [95:0] r;
    int i;
    r = '0;
    for (i = 0; i < 12; i++) r = {r[87:0], q[i]};
    return r;
  endfunction

  // 按 ID 查 golden 记录（期望值只来自 golden 文件）
  function automatic golden_vec find_vec(golden_parser p, string id);
    foreach (p.vecs[i])
      if (p.vecs[i].id == id) return p.vecs[i];
    return null;
  endfunction

  // 冒烟检查：失败计数 + 首个不匹配落 sb（通过项静默，节制刷屏）
  function automatic void smoke_check(bit cond, string tc, string msg);
    if (!cond) begin
      smoke_mismatch++;
      sb.fail(tc, msg);
      $display("[SMOKE][MISMATCH] %s: %s", tc, msg);
    end
  endfunction

  // 用例级冒烟判定（D-2026-12-08-7 覆盖率补强用例共用；PASS/FAIL 打印与计数）
  function automatic void smoke_verdict(string tc, int unsigned mism);
    if (mism == 0) begin
      n_tc_pass++;
      $display("[TESTCASE] %s : PASS (mismatch=0)", tc);
    end else begin
      n_tc_fail++;
      $display("[TESTCASE] %s : FAIL (mismatch=%0d)", tc, mism);
    end
  endfunction

  //--------------------------------------------------------------------
  // M4 时序契约驱动（negedge 激励、negedge 采样，单拍脉冲语义）
  //--------------------------------------------------------------------
  // i_iv_wr 单拍写脉冲（含 IV_RELOAD 语义）
  task automatic t_iv_write(input logic [1:0] sid, input logic [95:0] iv);
    @(negedge clk_data);
    i_iv_sid  = sid;
    i_iv_init = iv;
    i_iv_wr   = 1'b1;
    @(negedge clk_data);
    i_iv_wr   = 1'b0;
  endtask

  // i_pkt_start 单拍脉冲（仅 ST_CTR_IDLE 采样）
  task automatic t_pkt_start(input logic [1:0] sid, input logic [35:0] nblk);
    @(negedge clk_data);
    i_sid            = sid;
    i_payload_blocks = nblk;
    i_pkt_start      = 1'b1;
    @(negedge clk_data);
    i_pkt_start      = 1'b0;
  endtask

  //--------------------------------------------------------------------
  // 冒烟主流程：IV 写 → pkt_start → J0 拍 → adv 逐拍推进 → 尾拍 last
  // 期望值来源（红线）：golden 文件字段（IV/KS_N/PT_LEN）+ 期望文件格式
  //   §3.1 规则「KS 第 i 块 = E_K(inc32^i(J0))」→ 第 j 个载荷块（0 起）块号
  //   计数 = 2+j -> golden KS 块序 j+1。不读 DUT 内部信号。
  //--------------------------------------------------------------------
  task automatic run_packet(input string tc, input golden_vec v,
                            input logic [1:0] sid, input int unsigned nblk,
                            input int unsigned bubble_after = 9999);
    logic [95:0]  iv;
    logic [3:0]   exp_mask;
    logic [127:0] exp_blk;
    int unsigned  beats, b, k, j;
    iv = bytes2iv(v.iv);
    if (nblk == 0) nblk = 1;
    // golden 自洽前置：KS 块序必须覆盖要比对的载荷块数
    smoke_check(v.ks_n >= nblk, tc,
                $sformatf("golden self-check: KS_N=%0d >= payload_blocks=%0d", v.ks_n, nblk));
    beats = (nblk + 3) / 4;
    $display("[SMOKE] %s: IV=%024x payload_blocks=%0d beats=%0d KS_N=%0d PT_LEN=%0d",
             tc, iv, nblk, beats, v.ks_n, v.pt_len);
    $display("[SMOKE] %s: 期望块号序列（golden KS 块序推导）：block j 计数=%0d = 2+j -> KS 块 %0d = j+1 (j=0..%0d)",
             tc, 2, 1, nblk - 1);

    t_iv_write(sid, iv);
    t_pkt_start(sid, 36'(nblk));

    // J0 登记拍（1 拍 J0 登记延迟）：J0 可查、块号未发射
    smoke_check(o_j0_valid === 1'b1, tc, "o_j0_valid=1 at J0 beat");
    smoke_check(o_j0 === {iv, 32'h0000_0001}, tc,
                $sformatf("o_j0={IV,32'h1} exp=%032x act=%032x", {iv, 32'h0000_0001}, o_j0));
    smoke_check(o_ctr_valid === 4'h0, tc, "o_ctr_valid=0 at J0 beat (1 拍登记延迟)");

    // 拍推进：每拍「negedge 采样检查 → 同 negedge 置 adv → 下一 negedge 撤 adv」
    @(negedge clk_data);   // 进入 ST_CTR_RUN 第 0 拍
    for (b = 0; b < beats; b++) begin
      exp_mask = ((nblk - 4 * b) >= 4) ? 4'hF : 4'((1 << (nblk - 4 * b)) - 1);
      smoke_check(o_j0_valid === 1'b1, tc, $sformatf("beat%0d: o_j0_valid=1", b));
      smoke_check(o_sid === sid, tc, $sformatf("beat%0d: o_sid exp=%0d act=%0d", b, sid, o_sid));
      smoke_check(o_ctr_valid === exp_mask, tc,
                  $sformatf("beat%0d: mask exp=%b act=%b", b, exp_mask, o_ctr_valid));
      $display("[SMOKE] %s: beat%0d 计数 %0d..%0d -> golden KS 块 %0d..%0d",
               tc, b, 2 + 4 * b, 5 + 4 * b, 1 + 4 * b, 4 + 4 * b);
      for (k = 0; k < 4; k++) begin
        j = 4 * b + k;
        if (j < nblk) begin
          exp_blk = {iv, 32'(2 + j)};
          smoke_check(o_ctr_blocks[k * 128 +: 128] === exp_blk, tc,
                      $sformatf("beat%0d slot%0d: 块号 exp={IV,%0d}=%032x act=%032x",
                                b, k, 2 + j, exp_blk, o_ctr_blocks[k * 128 +: 128]));
        end
        else begin
          $display("[SMOKE][NOTE] %s: beat%0d slot%0d 超出载荷（j=%0d>=%0d）掩码无效，观测=%032x（不比对）",
                   tc, b, k, j, nblk, o_ctr_blocks[k * 128 +: 128]);
        end
      end
      smoke_check(o_err_len_overflow === 1'b0, tc, $sformatf("beat%0d: 无 E1", b));
      // i_blk_adv 单拍推进（末拍同拍带 i_blk_last）
      i_blk_adv  = 1'b1;
      i_blk_last = (b == beats - 1);
      @(negedge clk_data);
      i_blk_adv  = 1'b0;
      i_blk_last = 1'b0;
      // TC-COV-5（B 类）：RUN 态气泡拍——i_blk_adv=0 整 1 拍，输出须保持不变
      if (b == bubble_after && b != beats - 1) begin
        logic [3:0]    hold_mask;
        logic [511:0] hold_blk;
        hold_mask = o_ctr_valid;
        hold_blk  = o_ctr_blocks;
        @(negedge clk_data);
        smoke_check(o_j0_valid === 1'b1, tc, $sformatf("bubble@beat%0d: o_j0_valid 保持 1", b));
        smoke_check(o_ctr_valid === hold_mask, tc,
                    $sformatf("bubble@beat%0d: o_ctr_valid 保持（adv=0 不推进）", b));
        smoke_check(o_ctr_blocks === hold_blk, tc,
                    $sformatf("bubble@beat%0d: o_ctr_blocks 保持", b));
        $display("[SMOKE] %s: RUN 气泡拍@beat%0d（i_blk_adv=0）输出保持核对", tc, b);
      end
    end

    // 末拍 adv+last 后回 IDLE
    smoke_check(o_ctr_valid === 4'h0, tc, "o_ctr_valid=0 back to IDLE");
    smoke_check(o_j0_valid === 1'b0, tc, "o_j0_valid=0 back to IDLE");
    smoke_check(o_err_len_overflow === 1'b0, tc, "无 E1 残留");
  endtask

  //--------------------------------------------------------------------
  // 主流程
  //--------------------------------------------------------------------
  initial begin
    golden_vec   v;
    golden_vec   q[$];
    golden_parser p;
    tb_scoreboard sbn;          // 负测试用独立记分板
    golden_parser pn;
    int unsigned n_records;
    bit          found;
    int          err_before;

    sb      = new();
    n_tc_pass = 0;
    n_tc_fail = 0;

    if (!$value$plusargs("GOLDEN_FILE=%s", golden_file))
      golden_file = "../tools/golden/vectors/gcm_vectors_v0.txt";
    if (!$value$plusargs("LOCK_FILE=%s", lock_file))
      lock_file = "../tools/golden/gmssl.version.lock";

    $display("================================================================");
    $display("TB_UNIT_GCM_CTR：golden 解析自测 + M4 gcm_ctr DUT 联调冒烟（TC-INFR-1）");
    $display("  golden_file = %s", golden_file);
    $display("  lock_file   = %s", lock_file);
    $display("================================================================");

    //------------------------------------------------------------------
    // TC-PARSE-1：GCM-D01 加载 + 18 字段全量解析打印
    //------------------------------------------------------------------
    begin
      p = new(sb);
      p.parse_file(golden_file);
      n_records = p.n_record;
      found = 0;
      foreach (p.vecs[i])
        if (p.vecs[i].id == "GCM-D01") begin
          v = p.vecs[i];
          found = 1;
        end
      sb.check(found, "TC-PARSE-1", "GCM-D01 loaded from golden file");
      if (found) begin
        $display("---- GCM-D01 解析结果 ----");
        $display("  TYPE      = %s", v.typ);
        $display("  ID        = %s", v.id);
        $display("  SOURCE    = %s", v.source);
        $display("  STREAM    = %0d (单流语义，N=4 流由 TB 映射)", v.stream);
        $display("  KEY       = %s", bytes2hex(v.key));
        $display("  IV        = %s", bytes2hex(v.iv));
        $display("  AAD_LEN   = %0d", v.aad_len);
        $display("  AAD       = %s", bytes2hex(v.aad));
        $display("  PT_LEN    = %0d", v.pt_len);
        $display("  PT        = %s", bytes2hex(v.pt));
        $display("  CT        = %s", bytes2hex(v.ct));
        $display("  TAG       = %s", bytes2hex(v.tag));
        $display("  H         = %s", bytes2hex(v.h));
        $display("  RK[0]     = %08x ... RK[31] = %08x", v.rk[0], v.rk[31]);
        $display("  KS_N      = %0d", v.ks_n);
        $display("  KS[1]     = %s", hex_head(v.ks, 32));
        $display("  GHASH_Y_N = %0d", v.ghash_y_n);
        $display("  GHASH_Y[last] = ...%s", tail_hex(v.ghash_y, 32));
        $display("  字段数    = %0d (期望 18)", v.n_fields);
        sb.check(v.n_fields == 18, "TC-PARSE-1", "field count == 18");
      end else begin
        sb.fail("TC-PARSE-1", "GCM-D01 not found in golden file");
      end
      tc_verdict("TC-PARSE-1", sb);
    end

    //------------------------------------------------------------------
    // TC-PARSE-2：ID 唯一性（全文件 76 条记录无重复 ID）
    //------------------------------------------------------------------
    begin
      err_before = sb.err_cnt;
      sb.check(p.id_seen.num() == n_records, "TC-PARSE-2",
               $sformatf("ID unique: %0d unique IDs / %0d records", p.id_seen.num(), n_records));
      // 防御复核：逐条 ID 再查一遍重复
      begin
        string seen[string];
        int unsigned dup;
        dup = 0;
        foreach (p.vecs[i]) begin
          if (seen.exists(p.vecs[i].id)) dup++;
          else seen[p.vecs[i].id] = p.vecs[i].id;
        end
        sb.check(dup == 0, "TC-PARSE-2", $sformatf("re-scan duplicated IDs = %0d", dup));
      end
      $display("[TESTCASE] TC-PARSE-2 : %s (err=%0d)",
               (sb.err_cnt == err_before) ? "PASS" : "FAIL", sb.err_cnt - err_before);
      if (sb.err_cnt == err_before) n_tc_pass++; else begin n_tc_fail++; sb.report_first_fail(); end
    end

    //------------------------------------------------------------------
    // TC-PARSE-3（负测试）：未知字段必须报错（防格式漂移，防御项 D3）
    //------------------------------------------------------------------
    begin
      sbn = new();
      pn  = new(sbn);
      pn.feed_line("[VECTOR]");
      pn.feed_line("TYPE: SM4-GCM");
      pn.feed_line("ID: NEG-UNKNOWN-FIELD");
      pn.feed_line("SOURCE: tb synthetic negative case");
      pn.feed_line("STREAM: 1");
      pn.feed_line("KEY: 0123456789abcdeffedcba9876543210");
      pn.feed_line("IV: 000000000000000000000000");
      pn.feed_line("AAD_LEN: 1");
      pn.feed_line("AAD: 0b");
      pn.feed_line("PT_LEN: 1");
      pn.feed_line("PT: 0e");
      pn.feed_line("CT: bd");
      pn.feed_line("TAG: 64a9edfaa7ff021d016e374dc9d47c31");
      pn.feed_line("H: 2677f46b09c122cc975533105bd4a22a");
      pn.feed_line("RK: f12186f9 41662b61 5a6ab19a 7ba92077 367360f4 776a0c61 b6bb89b3 24763151 a520307c b7584dbd c30753ed 7ee55b57 6988608c 30d895b7 44ba14af 104495a1 d120b428 73b55fa3 cc874966 92244439 e89e641f 98ca015a c7159060 99e1fd2e b79bd80c 1d2115b0 0e228aeb f1780c81 428d3654 62293496 01cf72e5 9124a012");
      pn.feed_line("KS_N: 4");
      pn.feed_line("KS: b3136c044e95482d4f652e694f2741cda12512558b0ee7529bfda71530c140e19a251ba4fcc4244d9cccb00a7807943ab1b41e5f9b79573a4a2f52fe7c2fdc46");
      pn.feed_line("GHASH_Y_N: 3");
      pn.feed_line("GHASH_Y: 670a4f7fcaa894e26206ad9b6465b1ee4d4cd0303d3ad92bd3a8d9f00c2c44f22af0b60a98dcbf0d33f5981b513ce4dd");
      pn.feed_line("FOO_BAR: 00");                       // 未知字段注入
      pn.feed_line("[END]");
      tc_verdict_neg("TC-PARSE-3", sbn, "unknown field FOO_BAR");
    end

    //------------------------------------------------------------------
    // TC-PARSE-4（负测试）：缺失字段必须报错（防御项 D3）
    //------------------------------------------------------------------
    begin
      sbn = new();
      pn  = new(sbn);
      pn.feed_line("[VECTOR]");
      pn.feed_line("TYPE: SM4-GCM");
      pn.feed_line("ID: NEG-MISSING-TAG");
      pn.feed_line("SOURCE: tb synthetic negative case");
      pn.feed_line("STREAM: 1");
      pn.feed_line("KEY: 0123456789abcdeffedcba9876543210");
      pn.feed_line("IV: 000000000000000000000000");
      pn.feed_line("AAD_LEN: 1");
      pn.feed_line("AAD: 0b");
      pn.feed_line("PT_LEN: 1");
      pn.feed_line("PT: 0e");
      pn.feed_line("CT: bd");
      // TAG 故意缺失
      pn.feed_line("H: 2677f46b09c122cc975533105bd4a22a");
      pn.feed_line("RK: f12186f9 41662b61 5a6ab19a 7ba92077 367360f4 776a0c61 b6bb89b3 24763151 a520307c b7584dbd c30753ed 7ee55b57 6988608c 30d895b7 44ba14af 104495a1 d120b428 73b55fa3 cc874966 92244439 e89e641f 98ca015a c7159060 99e1fd2e b79bd80c 1d2115b0 0e228aeb f1780c81 428d3654 62293496 01cf72e5 9124a012");
      pn.feed_line("KS_N: 4");
      pn.feed_line("KS: b3136c044e95482d4f652e694f2741cda12512558b0ee7529bfda71530c140e19a251ba4fcc4244d9cccb00a7807943ab1b41e5f9b79573a4a2f52fe7c2fdc46");
      pn.feed_line("GHASH_Y_N: 3");
      pn.feed_line("GHASH_Y: 670a4f7fcaa894e26206ad9b6465b1ee4d4cd0303d3ad92bd3a8d9f00c2c44f22af0b60a98dcbf0d33f5981b513ce4dd");
      pn.feed_line("[END]");
      tc_verdict_neg("TC-PARSE-4", sbn, "missing field TAG");
    end

    //------------------------------------------------------------------
    // TC-PARSE-5（负测试）：KS 长度与 KS_N 不符必须报错（防御项 D2）
    //------------------------------------------------------------------
    begin
      sbn = new();
      pn  = new(sbn);
      pn.feed_line("[VECTOR]");
      pn.feed_line("TYPE: SM4-GCM");
      pn.feed_line("ID: NEG-KS-LEN");
      pn.feed_line("SOURCE: tb synthetic negative case");
      pn.feed_line("STREAM: 1");
      pn.feed_line("KEY: 0123456789abcdeffedcba9876543210");
      pn.feed_line("IV: 000000000000000000000000");
      pn.feed_line("AAD_LEN: 1");
      pn.feed_line("AAD: 0b");
      pn.feed_line("PT_LEN: 1");
      pn.feed_line("PT: 0e");
      pn.feed_line("CT: bd");
      pn.feed_line("TAG: 64a9edfaa7ff021d016e374dc9d47c31");
      pn.feed_line("H: 2677f46b09c122cc975533105bd4a22a");
      pn.feed_line("RK: f12186f9 41662b61 5a6ab19a 7ba92077 367360f4 776a0c61 b6bb89b3 24763151 a520307c b7584dbd c30753ed 7ee55b57 6988608c 30d895b7 44ba14af 104495a1 d120b428 73b55fa3 cc874966 92244439 e89e641f 98ca015a c7159060 99e1fd2e b79bd80c 1d2115b0 0e228aeb f1780c81 428d3654 62293496 01cf72e5 9124a012");
      pn.feed_line("KS_N: 4");
      pn.feed_line("KS: b3136c044e95482d4f652e694f2741cd");   // 长度 32 != 4*32
      pn.feed_line("GHASH_Y_N: 3");
      pn.feed_line("GHASH_Y: 670a4f7fcaa894e26206ad9b6465b1ee4d4cd0303d3ad92bd3a8d9f00c2c44f22af0b60a98dcbf0d33f5981b513ce4dd");
      pn.feed_line("[END]");
      tc_verdict_neg("TC-PARSE-5", sbn, ".KS");
    end

    //------------------------------------------------------------------
    // TC-PARSE-6（负测试）：[VECTOR]/[END] 未成对必须报错（防御项 D1）
    //------------------------------------------------------------------
    begin
      sbn = new();
      pn  = new(sbn);
      pn.feed_line("[VECTOR]");
      pn.feed_line("TYPE: SM4-GCM");
      pn.feed_line("ID: NEG-UNPAIRED");
      pn.finish();                        // EOF 收尾：未见 [END]
      tc_verdict_neg("TC-PARSE-6", sbn, "without [END]");
    end

    //------------------------------------------------------------------
    // TC-PARSE-7：golden_lib 版本指纹核对（防御项 D4，§2.3 判定顺序）
    //------------------------------------------------------------------
    begin
      err_before = sb.err_cnt;
      sb.check(p.check_fingerprint(lock_file), "TC-PARSE-7",
               "golden_lib fingerprint matches gmssl.version.lock");
      $display("[TESTCASE] TC-PARSE-7 : %s (err=%0d)",
               (sb.err_cnt == err_before) ? "PASS" : "FAIL", sb.err_cnt - err_before);
      if (sb.err_cnt == err_before) n_tc_pass++; else begin n_tc_fail++; sb.report_first_fail(); end
    end

    //------------------------------------------------------------------
    // TC-INFR-1（INFRA-1 冒烟）：M4 gcm_ctr DUT 联调——golden 期望文件 → TB → DUT → 比对
    // 激励：IV 写（单拍 IV_RELOAD）→ pkt_start → adv 逐拍推进（末拍 i_blk_last）
    // 比对：o_ctr_blocks 块号序列（J0+1 起、每拍 4 块预递增）-> golden KS 块序
    //   D01A：payload=ceil(PT_LEN/16)=1（尾拍截断），D01B：payload=KS_N=4（满拍 4 槽全比对）
    //   R001：payload=5（2 拍 + 尾拍截断），D09：payload=8（2 拍 +4 步进）
    //------------------------------------------------------------------
    begin
      golden_vec vd1, vr1, vd9;
      int unsigned n1;
      smoke_mismatch = 0;
      // 复位释放后再驱动（M4 契约：rst_data_n 异步低有效；复位期间输出为 0/不可观测）
      wait (rst_data_n === 1'b1);
      @(negedge clk_data);
      vd1 = find_vec(p, "GCM-D01");
      vr1 = find_vec(p, "GCM-R001");
      vd9 = find_vec(p, "GCM-D09");
      smoke_check(vd1 != null, "TC-INFR-1", "GCM-D01 loaded");
      smoke_check(vr1 != null, "TC-INFR-1", "GCM-R001 loaded");
      smoke_check(vd9 != null, "TC-INFR-1", "GCM-D09 loaded");
      if (vd1 != null) begin
        n1 = (vd1.pt_len + 15) / 16;
        if (n1 == 0) n1 = 1;
        run_packet("TC-INFR-1A", vd1, 2'd0, n1);        // GCM-D01 按真实包形
        run_packet("TC-INFR-1B", vd1, 2'd1, vd1.ks_n);  // GCM-D01 满 KS 块序
      end
      if (vr1 != null) run_packet("TC-INFR-1C", vr1, 2'd2, (vr1.pt_len + 15) / 16); // 多拍+尾拍截断
      if (vd9 != null) run_packet("TC-INFR-1D", vd9, 2'd3, (vd9.pt_len + 15) / 16); // 多拍 +4 步进
      $display("[SMOKE] MISMATCH_COUNT=%0d", smoke_mismatch);
      $display("[TESTCASE] TC-INFR-1 : %s (mismatch=%0d)",
               (smoke_mismatch == 0) ? "PASS" : "FAIL", smoke_mismatch);
      if (smoke_mismatch == 0) n_tc_pass++;
      else begin n_tc_fail++; sb.report_first_fail(); end
    end

    //------------------------------------------------------------------
    // D-2026-12-08-7 覆盖率补强定向用例（期望值来源：需求卡答 1.8/答 4.3、
    // ②-6 IV 递增裁决、gcm_ctr ICD 输出公式〔J0={IV,32'h1}、掩码=剩余块数截断〕；
    // 不读 DUT 内部信号、不新增 golden 期望）
    //------------------------------------------------------------------
    // TC-COV-1：E1 超限拒包（i_payload_blocks=2^32-1 > MAX_PAYLOAD_BLOCKS〔答 1.8〕）
    //   期望：o_err_len_overflow 脉冲 1 拍、不发 J0、不消耗 IV 编号（下包 J0 仍取写入 IV）
    begin
      logic [95:0] iv_e1;
      smoke_mismatch = 0;
      iv_e1 = 96'h0123_4567_89ab_cdef_0123_4567;
      t_iv_write(2'd0, iv_e1);
      t_pkt_start(2'd0, 36'h0_FFFF_FFFF);          // 2^32-1 > 2^32-2
      smoke_check(o_err_len_overflow === 1'b1, "TC-COV-1", "E1 pulse at OVF beat");
      smoke_check(o_j0_valid === 1'b0, "TC-COV-1", "no J0 emitted on OVF");
      @(negedge clk_data);
      smoke_check(o_err_len_overflow === 1'b0, "TC-COV-1", "E1 clears after 1 cycle");
      smoke_check(o_j0_valid === 1'b0, "TC-COV-1", "back to IDLE after OVF");
      // 不消耗 IV 编号：随后正常包 J0 仍取写入 IV 原值
      t_pkt_start(2'd0, 36'd1);
      smoke_check(o_j0 === {iv_e1, 32'h0000_0001}, "TC-COV-1",
                  $sformatf("J0 after OVF={IV,1} exp=%032x act=%032x",
                            {iv_e1, 32'h0000_0001}, o_j0));
      @(negedge clk_data);
      i_blk_adv = 1'b1; i_blk_last = 1'b1;
      @(negedge clk_data);
      i_blk_adv = 1'b0; i_blk_last = 1'b0;
      smoke_check(o_j0_valid === 1'b0, "TC-COV-1", "back to IDLE");
      smoke_verdict("TC-COV-1", smoke_mismatch);
    end

    // TC-COV-2：0 块载荷边界（J0 照发、RUN 拍掩码全 0〔ICD 掩码公式〕）
    //   2A：run_packet(nblk=0) 防御分支；2B：裸序列直驱 i_payload_blocks=0
    begin
      logic [95:0] iv_z;
      smoke_mismatch = 0;
      iv_z = 96'h0011_2233_4455_6677_8899_aabb;
      run_packet("TC-COV-2A", v, 2'd0, 0);          // nblk=0 -> run_packet 内部防御换算
      t_iv_write(2'd2, iv_z);
      t_pkt_start(2'd2, 36'd0);
      smoke_check(o_j0_valid === 1'b1, "TC-COV-2B", "J0 valid for 0-block pkt");
      smoke_check(o_j0 === {iv_z, 32'h0000_0001}, "TC-COV-2B",
                  $sformatf("J0={IV,1} exp=%032x act=%032x", {iv_z, 32'h0000_0001}, o_j0));
      smoke_check(o_ctr_valid === 4'h0, "TC-COV-2B", "no CTR block at J0 beat");
      @(negedge clk_data);
      smoke_check(o_j0_valid === 1'b1, "TC-COV-2B", "RUN with 0 remaining");
      smoke_check(o_ctr_valid === 4'h0, "TC-COV-2B", "mask=0 at RUN beat (0 blocks)");
      i_blk_adv = 1'b1; i_blk_last = 1'b1;
      @(negedge clk_data);
      i_blk_adv = 1'b0; i_blk_last = 1'b0;
      smoke_check(o_j0_valid === 1'b0, "TC-COV-2B", "back to IDLE");
      smoke_verdict("TC-COV-2B", smoke_mismatch);
    end

    // TC-COV-3A：同拍同流 IV 写 + 包启动（〔②-6〕写优先于递增、不改本包 J0）
    begin
      logic [95:0] iv_a, iv_b;
      smoke_mismatch = 0;
      iv_a = 96'h0aaa_0000_0000_0000_0000_0001;
      iv_b = 96'h0bbb_0000_0000_0000_0000_0002;
      t_iv_write(2'd1, iv_a);
      @(negedge clk_data);
      i_iv_sid = 2'd1; i_iv_init = iv_b; i_iv_wr = 1'b1;
      i_sid = 2'd1; i_payload_blocks = 36'd1; i_pkt_start = 1'b1;
      @(negedge clk_data);
      i_iv_wr = 1'b0; i_pkt_start = 1'b0;
      smoke_check(o_j0 === {iv_a, 32'h0000_0001}, "TC-COV-3A",
                  $sformatf("same-beat write: pkt J0 uses old ctr exp=%032x act=%032x",
                            {iv_a, 32'h0000_0001}, o_j0));
      @(negedge clk_data);
      i_blk_adv = 1'b1; i_blk_last = 1'b1;
      @(negedge clk_data);
      i_blk_adv = 1'b0; i_blk_last = 1'b0;
      t_pkt_start(2'd1, 36'd1);
      smoke_check(o_j0 === {iv_b, 32'h0000_0001}, "TC-COV-3A",
                  $sformatf("write wins over auto-inc: next J0 exp=%032x act=%032x",
                            {iv_b, 32'h0000_0001}, o_j0));
      @(negedge clk_data);
      i_blk_adv = 1'b1; i_blk_last = 1'b1;
      @(negedge clk_data);
      i_blk_adv = 1'b0; i_blk_last = 1'b0;
      smoke_verdict("TC-COV-3A", smoke_mismatch);
    end

    // TC-COV-3B：同拍异流 IV 写 + 包启动（异流写不影响本流、本流正常递增〔②-6〕）
    begin
      logic [95:0] iv_c, iv_d;
      smoke_mismatch = 0;
      iv_c = 96'h0ccc_0000_0000_0000_0000_0003;
      iv_d = 96'h0ddd_0000_0000_0000_0000_0004;
      t_iv_write(2'd2, iv_c);
      @(negedge clk_data);
      i_iv_sid = 2'd3; i_iv_init = iv_d; i_iv_wr = 1'b1;
      i_sid = 2'd2; i_payload_blocks = 36'd1; i_pkt_start = 1'b1;
      @(negedge clk_data);
      i_iv_wr = 1'b0; i_pkt_start = 1'b0;
      smoke_check(o_j0 === {iv_c, 32'h0000_0001}, "TC-COV-3B",
                  $sformatf("cross-sid write: pkt J0 unaffected exp=%032x act=%032x",
                            {iv_c, 32'h0000_0001}, o_j0));
      @(negedge clk_data);
      i_blk_adv = 1'b1; i_blk_last = 1'b1;
      @(negedge clk_data);
      i_blk_adv = 1'b0; i_blk_last = 1'b0;
      t_pkt_start(2'd2, 36'd1);
      smoke_check(o_j0 === {iv_c + 96'd1, 32'h0000_0001}, "TC-COV-3B",
                  $sformatf("auto-inc on start exp=%032x act=%032x",
                            {iv_c + 96'd1, 32'h0000_0001}, o_j0));
      @(negedge clk_data);
      i_blk_adv = 1'b1; i_blk_last = 1'b1;
      @(negedge clk_data);
      i_blk_adv = 1'b0; i_blk_last = 1'b0;
      t_pkt_start(2'd3, 36'd1);
      smoke_check(o_j0 === {iv_d, 32'h0000_0001}, "TC-COV-3B",
                  $sformatf("cross-sid write applied exp=%032x act=%032x",
                            {iv_d, 32'h0000_0001}, o_j0));
      @(negedge clk_data);
      i_blk_adv = 1'b1; i_blk_last = 1'b1;
      @(negedge clk_data);
      i_blk_adv = 1'b0; i_blk_last = 1'b0;
      smoke_verdict("TC-COV-3B", smoke_mismatch);
    end

    // TC-COV-4：辅助函数短入参边界（tail_hex 不截断路径，期望=golden TAG 原文）
    begin
      string th;
      smoke_mismatch = 0;
      th = tail_hex(v.tag, 32);
      smoke_check(th == bytes2hex(v.tag), "TC-COV-4",
                  $sformatf("tail_hex(short) passthrough exp=%s act=%s", bytes2hex(v.tag), th));
      smoke_verdict("TC-COV-4", smoke_mismatch);
    end

    // TC-COV-5（第二轮 B 类）：RUN 态气泡拍——beat 0 后插 1 拍 i_blk_adv=0，
    //   期望（ICD M4：i_blk_adv=0 不推进、输出保持）：o_j0_valid/o_ctr_valid/o_ctr_blocks
    //   气泡拍内不变，后续 beat 块号序列不受影响（仍由 golden KS 块序比对）
    begin
      golden_vec vb;
      smoke_mismatch = 0;
      vb = find_vec(p, "GCM-R001");
      if (vb == null) vb = v;
      run_packet("TC-COV-5", vb, 2'd0, (vb.pt_len + 15) / 16, 0);
      smoke_verdict("TC-COV-5", smoke_mismatch);
    end

    //------------------------------------------------------------------
    // 汇总（§7.2 + §6 PASS 标记）
    //------------------------------------------------------------------
    $display("================================================================");
    $display("用例汇总：total=%0d PASS=%0d FAIL=%0d", n_tc_pass + n_tc_fail, n_tc_pass, n_tc_fail);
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

  //--------------------------------------------------------------------
  // 尾部 hex 抽取（多块字段取末块）
  //--------------------------------------------------------------------
  function automatic string tail_hex(byte_q_t q, int nchars);
    string r;
    r = bytes2hex(q);
    if (r.len() > nchars) r = r.substr(r.len() - nchars, r.len() - 1);
    return r;
  endfunction

endmodule
