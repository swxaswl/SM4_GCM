//======================================================================
// tb/unit/tb_unit_gcm_ctr.sv — M4 gcm_ctr 单元测试平台骨架
// 状态：TB 骨架 + golden 期望文件解析自测（无 DUT 模式）；DUT 联调冒烟待小刘 RTL 交付
// 依据：PROJECT_RULES §7（自检/期望值来源/回归）；doc/verification_plan_draft_v0.2.md §2.4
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
  // DUT 接口信号（占位段——M4 gcm_ctr RTL 由小刘交付后联调冒烟）
  // 接口按 doc/icd_draft_v0.1.md 约定，本骨架只挂时钟/复位占位
  //--------------------------------------------------------------------
  logic clk_data;   // 数据域 200MHz
  logic clk_cfg;    // 配置域 100MHz
  logic rst_data_n; // 异步低有效、同步释放
  logic rst_cfg_n;

  // DUT 占位实例（RTL 未交付；交付后启用真实例并保留端口连线）
  // sm4_gcm_top u_dut ( .clk_data(clk_data), ... );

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
    $display("TB_UNIT_GCM_CTR 骨架：golden 期望文件解析自测（无 DUT 模式）");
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
