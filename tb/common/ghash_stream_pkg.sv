//======================================================================
// tb/common/ghash_stream_pkg.sv — GHASH 块流激励公共子集（进 lib_tb，tb_unit_ghash_core /
//       tb_unit_ghash_tag 共用）
// 依据：rtl/ghash_core/ghash_core.sv 接口契约（1 拍 = 4×128b，[0*128 +: 128]=块 0，
//       块内 byte0=[127:120]；i_blk_valid 4b 掩码；TUSER SOP/err/SID/PKT_LEN/AAD_LEN）；
//       tools/golden/expected_file_format.md §3.1（GHASH_Y 块序：AAD 块尾块右补零 →
//       CT 块尾块右补零 → 长度块；y_i=(y_{i-1}⊕X_i)·H）；
//       doc/verification_plan_draft_v0.2.md §2.4（TB 侧解析规范）。
// 功能：
//   1) ghash_beat_pack   ：字节流（AAD||CT）→ 按 ICD 契约打包 1 拍（诊断用 rev 变体见
//      ghash_beat_pack_rev，仅用于缺陷定位，不参与 TC-GCM-1 判定）；
//   2) ghash_window_ends ：TB 侧窗口切分模型（右对齐、不跨段、窗口 ≤4 块、段尾/长度块
//      截断），给出 GHASH_Y 可比对观测点（窗口末块下标）——RTL 4 路窗口结构仅在窗口
//      末暴露 y（Y 链 3 级回环，窗口内逐块中间值不可观测），如实记录；
//   3) 字节/块转换工具（byte0=[127:120]，大端拼块）。
// 红线（PROJECT_RULES §7.3）：本包只做激励打包与"可比对点"选择，期望值一律取 golden 字段。
// 编制：小孙（仿真验证）| 日期：2026-12-07
//======================================================================
package ghash_stream_pkg;

  import tb_utils_pkg::*;

  //--------------------------------------------------------------------
  // 字节队列 → 128b 块（byte0=[127:120]；越界字节补 0 = 尾块右补零）
  //--------------------------------------------------------------------
  function automatic logic [127:0] bytes_to_blk(byte_q_t q, int off);
    logic [127:0] r;
    r = '0;
    for (int k = 0; k < 16; k++)
      if (off + k < q.size()) r[127-8*k -: 8] = q[off+k];
    return r;
  endfunction

  // 取 GHASH_Y 第 idx 块（0 起）为 128b 值
  function automatic logic [127:0] y_entry(byte_q_t q, int idx);
    return bytes_to_blk(q, idx * 16);
  endfunction

  function automatic byte_q_t concat_q(byte_q_t a, byte_q_t b);
    byte_q_t r;
    r = a;
    foreach (b[i]) r.push_back(b[i]);
    return r;
  endfunction

  //--------------------------------------------------------------------
  // 字节流 → 1 拍（ICD 契约：i_blk_data[m*128 +: 128]=块 m；mask[m]=块 m 有效）
  //--------------------------------------------------------------------
  function automatic void ghash_beat_pack(byte_q_t stream, int beat_idx,
                                         output logic [511:0] data,
                                         output logic [3:0]   mask);
    int           n_blks;
    logic [127:0] lane;
    n_blks = (stream.size() + 15) / 16;
    data   = '0;
    mask   = 4'h0;
    for (int m = 0; m < 4; m++) begin
      if (beat_idx * 4 + m < n_blks) begin
        lane = bytes_to_blk(stream, (beat_idx * 4 + m) * 16);
        data[m*128 +: 128] = lane;
        mask[m]            = 1'b1;
      end
    end
  endfunction

  // 诊断变体：块 m 落 lane (3-m)（模拟 ghash_core.sv:249 反向 lane 取数的驱动口径；
  // 仅缺陷定位用，不参与 TC-GCM-1 判定）
  function automatic void ghash_beat_pack_rev(byte_q_t stream, int beat_idx,
                                             output logic [511:0] data,
                                             output logic [3:0]   mask);
    int           n_blks;
    logic [127:0] lane;
    n_blks = (stream.size() + 15) / 16;
    data   = '0;
    mask   = 4'h0;
    for (int m = 0; m < 4; m++) begin
      if (beat_idx * 4 + m < n_blks) begin
        lane = bytes_to_blk(stream, (beat_idx * 4 + m) * 16);
        data[(3-m)*128 +: 128] = lane;
        mask[m]                = 1'b1;
      end
    end
  endfunction

  //--------------------------------------------------------------------
  // TB 侧窗口切分模型（与 ghash_core 窗口发射判定同构）：
  //   块序 0..n-1：AAD 块（尾块下标 m_aad）→ CT 块（尾块下标 m_ct）→ 长度块（n-1）；
  //   头窗规模 = min(4, 首个段尾/长度块标记 + 1)，窗口不跨段；
  //   返回每个窗口的末块下标 = y 可观测点（GHASH_Y 下标）。
  //--------------------------------------------------------------------
  function automatic void ghash_window_ends(int n_aad_blk, int n_ct_blk, ref int ends[$]);
    int n, pos, k;
    int m_aad, m_ct;
    n     = n_aad_blk + n_ct_blk + 1;
    m_aad = n_aad_blk - 1;
    m_ct  = n_aad_blk + n_ct_blk - 1;
    ends.delete();
    pos = 0;
    while (pos < n) begin
      k = 1;
      for (int p = 0; p < 4; p++) begin
        if (pos + p < n) begin
          k = p + 1;
          if ((pos + p == m_aad) || (pos + p == m_ct) || (pos + p == n - 1)) break;
        end
      end
      ends.push_back(pos + k - 1);
      pos += k;
    end
  endfunction

endpackage
