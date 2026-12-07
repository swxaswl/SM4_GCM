//======================================================================
// tb/common/golden_file_pkg.sv — golden 期望文件解析器（TB 公共子集，进 lib_tb）
// 依据：tools/golden/expected_file_format.md §5
//       + doc/verification_plan_draft_v0.2.md §2.4 TB 侧解析规范（确认稿）5 条
// 防御项（§2.4）：
//   D1 [VECTOR]/[END] 成对；记录外字段行、记录内注释、文件尾未闭合 = 格式错误
//   D2 多块值按 *_N 切块：len(KS)=KS_N*32、len(GHASH_Y)=GHASH_Y_N*32 hex；
//      RK 按空白切 32 项、各 8 hex
//   D3 自洽校验：AAD_LEN/PT_LEN>=1；KS_N=max(4,ceil(PT_LEN/16))；
//      GHASH_Y_N=ceil(AAD_LEN/16)+ceil(PT_LEN/16)+1；ID 唯一；
//      未知字段/缺失字段 = 格式错误（防格式漂移）
//   D4 版本指纹：文件头 # golden_lib: <v> 与 tools/golden/gmssl.version.lock 的
//      version/commit 对账通过后才允许比对（§2.3）
//   D5 报错口径：ID+字段名+期望/实际 hex 前 16 字符+多块字段块序号；
//      hex 归一化小写后比对（对齐 check 模式大小写不敏感口径）
// 红线（PROJECT_RULES §7.3）：期望值只来自 golden 文件，禁止读 DUT 内部信号生成期望。
// 编制：小孙（仿真验证）| 日期：2026-12-07
//======================================================================
package golden_file_pkg;

  import tb_utils_pkg::*;

  //--------------------------------------------------------------------
  // 一条 SM4-GCM 向量记录（18 字段，expected_file_format.md §3）
  //--------------------------------------------------------------------
  class golden_vec;
    string   typ;          // TYPE
    string   id;           // ID
    string   source;       // SOURCE（自由字符串，按第一个冒号切分，值内允许空格）
    int      stream;       // STREAM（本版=1）
    byte_q_t key;          // KEY  16B
    byte_q_t iv;           // IV   12B（恒 96bit）
    int      aad_len;      // AAD_LEN（>=1）
    byte_q_t aad;          // AAD
    int      pt_len;       // PT_LEN（>=1）
    byte_q_t pt;           // PT
    byte_q_t ct;           // CT
    byte_q_t tag;          // TAG  16B（恒 128bit）
    byte_q_t h;            // H    16B
    int unsigned rk[32];   // RK   32 个轮密钥
    int      ks_n;         // KS_N（=max(4,ceil(PT_LEN/16))，恒>=4）
    byte_q_t ks;           // KS   KS_N*16B
    int      ghash_y_n;    // GHASH_Y_N（=aad块+ct块+1）
    byte_q_t ghash_y;      // GHASH_Y
    int      n_fields;     // 本记录字段行数（校验=18）
  endclass

  //--------------------------------------------------------------------
  // 解析器：feed_line() 逐行 + parse_file() 文件模式 + finish() 收尾
  //--------------------------------------------------------------------
  class golden_parser;
    tb_scoreboard sb;

    // 文件头元数据（# <key>: <value>，golden_lib 必查）
    string hdr[string];
    bit    has_golden_lib;

    // 记录状态机
    bit    in_rec;
    int    rec_start_line;
    string fval[string];
    string fname_order[$];

    // 统计
    int       line_no;
    int       n_record;
    golden_vec vecs[$];       // 已提交 SM4-GCM 记录
    bit       id_seen[string];

    function new(tb_scoreboard sbs);
      sb             = sbs;
      has_golden_lib = 0;
      in_rec         = 0;
      rec_start_line = 0;
      line_no        = 0;
      n_record       = 0;
    endfunction

    //------------------------------------------------------------------
    // 行级入口
    //------------------------------------------------------------------
    function automatic void feed_line(string raw);
      string line, nm, vl;
      int    ci;

      line_no++;
      line = strip(raw);
      if (line.len() == 0) return;                    // 空行跳过

      if (line.substr(0, 0) == "#") begin             // 头部注释行
        if (in_rec) begin
          sb.fail($sformatf("line %0d (%s)", line_no, "comment"),
                  "comment line inside [VECTOR]..[END] record");
          return;
        end
        ci = str_find_byte(line, ":");
        if (ci <= 0) return;                          // 纯注释（无 key: value）忽略
        nm = strip(line.substr(1, ci - 1));           // 去掉开头 '#'
        vl = strip(line.substr(ci + 1, line.len() - 1));
        if (nm.len() == 0) return;
        hdr[nm] = vl;
        if (nm == "golden_lib") has_golden_lib = 1;
        return;
      end

      if (line == "[VECTOR]") begin                   // D1: 成对提交
        if (in_rec) begin
          sb.fail($sformatf("line %0d", line_no),
                  $sformatf("nested [VECTOR] (record started at line %0d)", rec_start_line));
          return;
        end
        in_rec         = 1;
        rec_start_line = line_no;
        fval.delete();
        fname_order.delete();
        return;
      end

      if (line == "[END]") begin
        if (!in_rec) begin
          sb.fail($sformatf("line %0d", line_no), "orphan [END] without [VECTOR]");
          return;
        end
        commit_record();
        in_rec = 0;
        return;
      end

      // 字段行：NAME: value（NAME 与冒号间无空格、冒号后一个空格〔§2〕）
      if (!in_rec) begin
        sb.fail($sformatf("line %0d", line_no), "field line outside [VECTOR]..[END] record");
        return;
      end
      ci = str_find_byte(line, ":");
      if (ci <= 0) begin
        sb.fail($sformatf("line %0d", line_no),
                $sformatf("bad field line (no colon): '%s'", line.substr(0, imin(20, line.len() - 1))));
        return;
      end
      nm = line.substr(0, ci - 1);
      if (nm.len() == 0 || str_has_space(nm)) begin
        sb.fail($sformatf("line %0d", line_no),
                $sformatf("bad field NAME '%s' (no space allowed before colon)", nm));
        return;
      end
      if (ci + 1 > line.len() - 1 || line.substr(ci + 1, ci + 1) != " ") begin
        sb.fail($sformatf("line %0d", line_no),
                $sformatf("field %s: expect exactly one space after colon", nm));
        return;
      end
      begin
        string raw;
        raw = line.substr(ci + 2, line.len() - 1);
        if (raw.len() > 0 && raw.getc(0) == 8'h20) begin
          sb.fail($sformatf("line %0d", line_no),
                  $sformatf("field %s: more than one space after colon", nm));
          return;
        end
        vl = strip(raw);
      end
      if (fval.exists(nm)) begin
        sb.fail($sformatf("line %0d", line_no), $sformatf("duplicated field %s", nm));
        return;
      end
      fval[nm]   = vl;
      fname_order.push_back(nm);
    endfunction

    function automatic int imin(int a, int b);
      return (a < b) ? a : b;
    endfunction

    //------------------------------------------------------------------
    // 文件模式
    //------------------------------------------------------------------
    function automatic void parse_file(string path);
      int    fd;
      string line;
      fd = $fopen(path, "r");
      if (fd == 0) begin
        sb.fail("parse_file", {"cannot open golden file ", path});
        return;
      end
      while (fget_line(fd, line)) feed_line(line);
      $fclose(fd);
      finish();
    endfunction

    // D1/D4 收尾检查
    function automatic void finish();
      if (in_rec)
        sb.fail($sformatf("line %0d", rec_start_line), "[VECTOR] without [END] at EOF");
      if (!has_golden_lib)
        sb.fail("header", "missing '# golden_lib: ...' version fingerprint line in file header");
    endfunction

    //------------------------------------------------------------------
    // 记录提交（D3：未知字段/缺失字段 = 格式错误）
    //------------------------------------------------------------------
    function automatic void commit_record();
      string typ;
      n_record++;
      if (!fval.exists("TYPE")) begin
        sb.fail($sformatf("line %0d", rec_start_line), "record missing TYPE field");
        return;
      end
      typ = fval["TYPE"];
      case (typ)
        "SM4-GCM":      commit_gcm();
        "SM4-BLOCK-KAT": commit_kat();
        default:
          sb.fail($sformatf("line %0d", rec_start_line),
                  $sformatf("unknown record TYPE '%s'", typ));
      endcase
    endfunction

    function automatic bit in_list(string nm, string req[]);
      foreach (req[i]) if (req[i] == nm) return 1;
      return 0;
    endfunction

    // D3 上半：未知/缺失字段检查
    function automatic bit check_fields(string req[], string tname);
      bit ok;
      ok = 1;
      foreach (req[i])
        if (!fval.exists(req[i])) begin
          sb.fail($sformatf("line %0d", rec_start_line),
                  $sformatf("%s record: missing field %s", tname, req[i]));
          ok = 0;
        end
      foreach (fname_order[i])
        if (!in_list(fname_order[i], req)) begin
          sb.fail($sformatf("line %0d", rec_start_line),
                  $sformatf("%s record: unknown field %s (format drift)", tname, fname_order[i]));
          ok = 0;
        end
      return ok;
    endfunction

    // D5：统一 hex 字段校验（长度 + hex 字符）
    function automatic bit chk_hex(string id, string fld, string s, int nbytes);
      string loc;
      loc = {"record@", $sformatf("line %0d", rec_start_line), " ID=", (id == "" ? "?" : id), ".", fld};
      if (s.len() != nbytes * 2) begin
        sb.fail(loc, $sformatf("length %0d != %0d hex chars (got '%s...')",
                               s.len(), nbytes * 2, s.substr(0, imin(15, s.len() - 1))));
        return 0;
      end
      if (!is_hex_str(s)) begin
        sb.fail(loc, $sformatf("non-hex char in '%s...'", s.substr(0, imin(15, s.len() - 1))));
        return 0;
      end
      return 1;
    endfunction

    function automatic bit chk_dec(string id, string fld, string s, ref int val);
      string loc;
      loc = {"record@", $sformatf("line %0d", rec_start_line), " ID=", (id == "" ? "?" : id), ".", fld};
      if (!is_digits(s)) begin
        sb.fail(loc, $sformatf("not a decimal number: '%s'", s));
        return 0;
      end
      val = s.atoi();
      return 1;
    endfunction

    //------------------------------------------------------------------
    // SM4-GCM：18 字段 + D2/D3 自洽校验
    //------------------------------------------------------------------
    function automatic void commit_gcm();
      string req[18];
      golden_vec v;
      string id, loc;
      bit ok;
      int exp_ks_n, exp_y_n, blk_aad, blk_ct;
      string words[$];
      string str_dummy;

      req = '{"TYPE", "ID", "SOURCE", "STREAM", "KEY", "IV", "AAD_LEN", "AAD",
             "PT_LEN", "PT", "CT", "TAG", "H", "RK", "KS_N", "KS",
             "GHASH_Y_N", "GHASH_Y"};

      ok = check_fields(req, "SM4-GCM");
      id = fval.exists("ID") ? fval["ID"] : "";
      if (!ok) return;

      v = new();
      v.n_fields = fname_order.size();
      v.typ      = fval["TYPE"];
      v.id       = id;
      v.source   = fval["SOURCE"];

      // ---- 标量整数 ----
      if (!chk_dec(id, "STREAM", fval["STREAM"], v.stream)) return;
      if (v.stream != 1)
        sb.fail({id, ".STREAM"}, $sformatf("unsupported stream semantics %0d (this golden version = 1)", v.stream));
      if (!chk_dec(id, "AAD_LEN", fval["AAD_LEN"], v.aad_len)) return;
      if (!chk_dec(id, "PT_LEN",  fval["PT_LEN"],  v.pt_len))  return;
      if (!chk_dec(id, "KS_N",    fval["KS_N"],    v.ks_n))    return;
      if (!chk_dec(id, "GHASH_Y_N", fval["GHASH_Y_N"], v.ghash_y_n)) return;

      // ---- 定长 hex 字段 ----
      if (chk_hex(id, "KEY",  fval["KEY"],  16)) v.key  = hex2bytes(fval["KEY"]);
      if (chk_hex(id, "IV",   fval["IV"],   12)) v.iv   = hex2bytes(fval["IV"]);
      if (chk_hex(id, "TAG",  fval["TAG"],  16)) v.tag  = hex2bytes(fval["TAG"]);
      if (chk_hex(id, "H",    fval["H"],    16)) v.h    = hex2bytes(fval["H"]);

      // ---- 变长字段（长度对齐 *_LEN / *_N）----
      if (chk_hex(id, "AAD", fval["AAD"], v.aad_len)) v.aad = hex2bytes(fval["AAD"]);
      if (chk_hex(id, "PT",  fval["PT"],  v.pt_len))  v.pt  = hex2bytes(fval["PT"]);
      if (chk_hex(id, "CT",  fval["CT"],  v.pt_len))  v.ct  = hex2bytes(fval["CT"]);
      if (chk_hex(id, "KS",  fval["KS"],  v.ks_n * 16)) v.ks = hex2bytes(fval["KS"]);
      if (chk_hex(id, "GHASH_Y", fval["GHASH_Y"], v.ghash_y_n * 16)) v.ghash_y = hex2bytes(fval["GHASH_Y"]);

      // ---- RK：32 项、各 8 hex ----
      begin
        int unsigned val32;
        split_ws(fval["RK"], words);
        if (words.size() != 32) begin
          sb.fail({id, ".RK"}, $sformatf("expect 32 space-separated words, got %0d", words.size()));
        end else begin
          foreach (words[i]) begin
            if (words[i].len() != 8 || !is_hex_str(words[i])) begin
              sb.fail({id, ".RK"}, $sformatf("word %0d bad (expect 8 hex): '%s'", i, words[i]));
            end else begin
              if ($sscanf(words[i], "%h", val32) != 1) val32 = 0;
              v.rk[i] = val32;
            end
          end
        end
      end

      // ---- D3 自洽校验（TB 复算，与 §3/§3.1 一致）----
      if (v.aad_len < 1) sb.fail({id, ".AAD_LEN"}, "AAD_LEN must be >= 1 (0-byte AAD not supported)");
      if (v.pt_len  < 1) sb.fail({id, ".PT_LEN"},  "PT_LEN must be >= 1 (0-byte PT not covered)");
      exp_ks_n = (v.pt_len + 15) / 16;
      if (exp_ks_n < 4) exp_ks_n = 4;
      if (v.ks_n != exp_ks_n)
        sb.fail({id, ".KS_N"}, $sformatf("self-check mismatch: got %0d, expect max(4,ceil(PT_LEN/16))=%0d",
                                         v.ks_n, exp_ks_n));
      blk_aad  = (v.aad_len + 15) / 16;
      blk_ct   = (v.pt_len + 15) / 16;
      exp_y_n  = blk_aad + blk_ct + 1;
      if (v.ghash_y_n != exp_y_n)
        sb.fail({id, ".GHASH_Y_N"}, $sformatf("self-check mismatch: got %0d, expect ceil(AAD_LEN/16)+ceil(PT_LEN/16)+1=%0d",
                                              v.ghash_y_n, exp_y_n));

      // ---- ID 唯一 ----
      if (id_seen.exists(id)) begin
        sb.fail($sformatf("line %0d", rec_start_line), $sformatf("duplicated vector ID '%s'", id));
      end else begin
        id_seen[id] = 1;
      end

      vecs.push_back(v);
    endfunction

    //------------------------------------------------------------------
    // SM4-BLOCK-KAT：9 字段（§4 + STREAM；2026-12-07 勘误：生成器按 §3 通用字段
    // 惯例同时输出 STREAM: 1，而 §4 字段表漏列 → 解析器以 golden 文件实际格式为准
    // 接受并校验 STREAM==1；§4 文档补列 STREAM 提请小高/晓意裁决，见 KAT 仿真报告）
    //------------------------------------------------------------------
    function automatic void commit_kat();
      string req[9];
      string id;
      bit ok;
      int  iter;
      int  stream;
      string words[$];
      int unsigned val32;

      req = '{"TYPE", "ID", "SOURCE", "STREAM", "KEY", "PT", "CT", "ITER", "RK"};
      ok  = check_fields(req, "SM4-BLOCK-KAT");
      id  = fval.exists("ID") ? fval["ID"] : "";
      if (!ok) return;

      chk_hex(id, "KEY", fval["KEY"], 16);
      chk_hex(id, "PT",  fval["PT"],  16);
      chk_hex(id, "CT",  fval["CT"],  16);
      chk_dec(id, "ITER", fval["ITER"], iter);
      if (chk_dec(id, "STREAM", fval["STREAM"], stream))
        if (stream != 1)
          sb.fail({id, ".STREAM"}, $sformatf("unsupported stream semantics %0d (this golden version = 1)", stream));
      split_ws(fval["RK"], words);
      if (words.size() != 32)
        sb.fail({id, ".RK"}, $sformatf("expect 32 words, got %0d", words.size()));
      else
        foreach (words[i])
          if (words[i].len() != 8 || !is_hex_str(words[i]))
            sb.fail({id, ".RK"}, $sformatf("word %0d bad: '%s'", i, words[i]));

      if (id_seen.exists(id))
        sb.fail($sformatf("line %0d", rec_start_line), $sformatf("duplicated vector ID '%s'", id));
      else
        id_seen[id] = 1;
    endfunction

    // 只解析文件头（# 注释行），不读记录；供版本指纹独立核对
    function automatic void parse_header_file(string path);
      int    fd;
      string line;
      fd = $fopen(path, "r");
      if (fd == 0) begin
        sb.fail("parse_header_file", {"cannot open golden file ", path});
        return;
      end
      while (fget_line(fd, line)) begin
        if (line.len() == 0) continue;
        if (line.substr(0, 0) == "#") feed_line(line);
        else break;                       // 首个非注释行即出文件头
      end
      $fclose(fd);
      if (!has_golden_lib)
        sb.fail("header", "missing '# golden_lib: ...' version fingerprint line in file header");
    endfunction

    //------------------------------------------------------------------
    // D4：golden_lib 版本指纹对 gmssl.version.lock 对账
    // 通过返回 1；该检查通过前禁止判 RTL 缺陷（§2.3 比对失败判定顺序）
    //------------------------------------------------------------------
    function automatic bit check_fingerprint(string lock_path);
      int    fd, ci;
      string line, key, val;
      string lock_ver, lock_commit;
      string gl;

      fd = $fopen(lock_path, "r");
      if (fd == 0) begin
        sb.fail("fingerprint", {"cannot open version lock file ", lock_path});
        return 0;
      end
      lock_ver     = "";
      lock_commit  = "";
      while (fget_line(fd, line)) begin
        if (line.len() == 0) continue;
        if (line.substr(0, 0) == "#" || line.substr(0, 0) == "[") continue;
        ci = str_find_byte(line, "=");
        if (ci <= 0) continue;
        key = strip(line.substr(0, ci - 1));
        val = strip(line.substr(ci + 1, line.len() - 1));
        if (key == "version") lock_ver    = val;
        if (key == "commit")  lock_commit = val;
      end
      $fclose(fd);

      if (!has_golden_lib) begin
        sb.fail("fingerprint", "no golden_lib header in golden file; cannot verify version");
        return 0;
      end
      gl = hdr["golden_lib"];
      if (lock_ver == "" || lock_commit == "") begin
        sb.fail("fingerprint", {"lock file missing version/commit: ", lock_path});
        return 0;
      end
      if (!str_contains(gl, lock_ver) || !str_contains(gl, lock_commit)) begin
        sb.fail("fingerprint",
                $sformatf("golden_lib mismatch: file='%s' vs lock: version=%s commit=%s",
                          gl, lock_ver, lock_commit));
        return 0;
      end
      $display("[%0t][INFO] golden_lib fingerprint OK: %s (lock: GmSSL %s %s)",
               $time, gl, lock_ver, lock_commit);
      return 1;
    endfunction

    //------------------------------------------------------------------
    // D5 比对服务：ID+字段名+期望/实际 hex 前 16 字符+多块字段块序号
    // blk < 0 表示整字段；blk >= 1 表示多块字段的第 blk 块（1 起）
    //------------------------------------------------------------------
    function automatic bit cmp_field(string id, string fld, byte_q_t exp_q, byte_q_t act_q, int blk = -1);
      string loc;
      string exp_h, act_h;
      if (blk >= 1) loc = $sformatf("%s.%s blk=%0d", id, fld, blk);
      else          loc = $sformatf("%s.%s", id, fld);
      exp_h = hex_head(exp_q);
      act_h = hex_head(act_q);
      if (exp_q.size() != act_q.size()) begin
        sb.fail(loc, $sformatf("size mismatch: expect %0d bytes ('%s...'), actual %0d bytes ('%s...')",
                               exp_q.size(), exp_h, act_q.size(), act_h));
        return 0;
      end
      // hex 归一化小写比较（bytes2hex 已输出小写）
      foreach (exp_q[i])
        if (exp_q[i] != act_q[i]) begin
          sb.fail(loc, $sformatf("expect='%s...' actual='%s...' (first 16 hex chars)", exp_h, act_h));
          return 0;
        end
      return 1;
    endfunction

    // 多块字段逐块比对（KS/GHASH_Y）：块序号 1 起
    function automatic bit cmp_blocks(string id, string fld, byte_q_t exp_q, byte_q_t act_q, int blk_bytes = 16);
      byte_q_t eb, ab;
      int n;
      bit ok;
      ok = 1;
      n  = (exp_q.size() > act_q.size()) ? exp_q.size() : act_q.size();
      for (int b = 0; b * blk_bytes < n; b++) begin
        eb.delete();
        ab.delete();
        for (int i = 0; i < blk_bytes; i++) begin
          if (b * blk_bytes + i < exp_q.size()) eb.push_back(exp_q[b * blk_bytes + i]);
          if (b * blk_bytes + i < act_q.size()) ab.push_back(act_q[b * blk_bytes + i]);
        end
        if (!cmp_field(id, fld, eb, ab, b + 1)) ok = 0;
      end
      return ok;
    endfunction

  endclass

endpackage
