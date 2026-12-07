//======================================================================
// tb/common/tb_utils_pkg.sv — TB 公共子集：工具函数 + 自检记分板（进 lib_tb）
// 依据：PROJECT_RULES §7.2（自检：PASS/FAIL + 错误计数 + 首个不匹配位置）
// 编制：小孙（仿真验证）| 日期：2026-12-07
//======================================================================
package tb_utils_pkg;

  typedef byte unsigned byte_q_t[$];

  //--------------------------------------------------------------------
  // 字符/串工具
  //--------------------------------------------------------------------
  // 空白判定含 NUL（$fgets 缓冲转 string 后可能带尾部 NUL 填充）
  function automatic bit is_ws(byte c);
    return (c == 8'h00) || (c == 8'h20) || (c == 8'h09) || (c == 8'h0d) || (c == 8'h0a);
  endfunction

  function automatic bit is_digits(string s);
    if (s.len() == 0) return 0;
    for (int i = 0; i < s.len(); i++) begin
      byte c = s.getc(i);
      if (c < "0" || c > "9") return 0;
    end
    return 1;
  endfunction

  function automatic bit is_hex_ch(byte c);
    return (c >= "0" && c <= "9") || (c >= "a" && c <= "f") || (c >= "A" && c <= "F");
  endfunction

  function automatic bit is_hex_str(string s);
    if (s.len() == 0) return 0;
    for (int i = 0; i < s.len(); i++)
      if (!is_hex_ch(s.getc(i))) return 0;
    return 1;
  endfunction

  function automatic byte hex_val(byte c);
    if (c >= "0" && c <= "9") return c - "0";
    if (c >= "a" && c <= "f") return c - "a" + 10;
    if (c >= "A" && c <= "F") return c - "A" + 10;
    return 0;
  endfunction

  // 去首尾空白（空格/TAB/CR/LF）
  function automatic string strip(string s);
    int a, b;
    a = 0;
    b = s.len() - 1;
    while (a <= b && is_ws(s.getc(a))) a++;
    while (b >= a && is_ws(s.getc(b))) b--;
    if (b < a) return "";
    return s.substr(a, b);
  endfunction

  // 首个字节位置；未找到返回 -1（string 无 find 方法，手写）
  function automatic int str_find_byte(string s, byte ch);
    for (int i = 0; i < s.len(); i++)
      if (s.getc(i) == ch) return i;
    return -1;
  endfunction

  function automatic bit str_has_space(string s);
    for (int i = 0; i < s.len(); i++)
      if (is_ws(s.getc(i))) return 1;
    return 0;
  endfunction

  function automatic bit str_contains(string s, string sub);
    int n, m;
    n = s.len();
    m = sub.len();
    if (m == 0 || m > n) return 0;
    for (int i = 0; i + m <= n; i++)
      if (s.substr(i, i + m - 1) == sub) return 1;
    return 0;
  endfunction

  // 按空白切词
  function automatic void split_ws(string s, ref string words[$]);
    int i, n;
    string cur;
    words.delete();
    i = 0;
    n = s.len();
    while (i < n) begin
      while (i < n && is_ws(s.getc(i))) i++;
      cur = "";
      while (i < n && !is_ws(s.getc(i))) begin
        cur = {cur, $sformatf("%c", s.getc(i))};
        i++;
      end
      if (cur.len() > 0) words.push_back(cur);
    end
  endfunction

  //--------------------------------------------------------------------
  // hex/byte 转换
  //--------------------------------------------------------------------
  function automatic byte_q_t hex2bytes(string s);
    byte_q_t q;
    q.delete();
    for (int i = 0; i + 1 < s.len(); i += 2)
      q.push_back((hex_val(s.getc(i)) << 4) | hex_val(s.getc(i + 1)));
    return q;
  endfunction

  function automatic string bytes2hex(byte_q_t q);
    string r;
    r = "";
    foreach (q[i]) r = {r, $sformatf("%02x", q[i])};
    return r;
  endfunction

  // 报错口径：hex 前 nchars 个字符（规则 §2.4 D5，默认前 16 字符）
  function automatic string hex_head(byte_q_t q, int nchars = 16);
    string r;
    r = bytes2hex(q);
    if (r.len() > nchars) r = r.substr(0, nchars - 1);
    return r;
  endfunction

  //--------------------------------------------------------------------
  // 按行读文件（$fgets 到 reg 缓冲再转 string，行尾 CR/LF 由 strip 去除）
  //--------------------------------------------------------------------
  localparam int TB_MAX_LINE_BYTES = 8192;

  function automatic bit fget_line(int fd, ref string line);
    reg [8*TB_MAX_LINE_BYTES-1:0] line_buf;   // buf 为 SV 保留字，改名 line_buf
    line_buf = '0;
    if ($fgets(line_buf, fd) == 0) return 0;
    line = strip($sformatf("%0s", line_buf));
    return 1;
  endfunction

  //--------------------------------------------------------------------
  // 自检记分板（规则 §7.2：PASS/FAIL + 错误计数 + 首个不匹配位置）
  //--------------------------------------------------------------------
  class tb_scoreboard;
    int unsigned err_cnt;
    string       first_fail_loc;
    string       first_fail_msg;
    string       msgs[$];       // 全部失败消息（供负测试断言"必须报错"用）

    function new();
      err_cnt       = 0;
      first_fail_loc = "";
      first_fail_msg = "";
    endfunction

    function void fail(string loc, string msg);
      err_cnt++;
      msgs.push_back({"[", loc, "] ", msg});
      if (first_fail_loc == "") begin
        first_fail_loc = loc;
        first_fail_msg = msg;
      end
      $display("[%0t][FAIL] %s : %s", $time, loc, msg);
    endfunction

    // 负测试断言：失败消息中是否包含指定子串
    function bit saw(string pat);
      foreach (msgs[i]) if (str_contains(msgs[i], pat)) return 1;
      return 0;
    endfunction

    function void pass(string loc, string msg);
      $display("[%0t][PASS] %s : %s", $time, loc, msg);
    endfunction

    // 用例级判定：打印 PASS/FAIL 与错误计数
    function void check(bit cond, string tc, string msg);
      if (cond) $display("[%0t][TEST] %s : PASS (err=0) %s", $time, tc, msg);
      else      $display("[%0t][TEST] %s : FAIL (err=%0d) %s", $time, tc, err_cnt, msg);
    endfunction

    function void report_first_fail();
      if (first_fail_loc != "")
        $display("[FIRST_MISMATCH] loc=%s : %s", first_fail_loc, first_fail_msg);
    endfunction
  endclass

endpackage
