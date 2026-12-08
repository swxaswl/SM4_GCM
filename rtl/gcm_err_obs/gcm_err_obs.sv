// =============================================================================
// 文件：rtl/gcm_err_obs/gcm_err_obs.sv（一文件一模块）
// 模块：gcm_err_obs —— M10：错误统计与观测（错误汇总 + 32b 回绕计数器组 + ILA 观测预留）
// 依据：doc/microarch_v0.3.md §2 M10 / §5 C6/C7 落点表；
//       doc/icd_draft_v0.1.md v0.5 §5（E1~E6 信号名/极性【AI 提案】，按提案实现并列入
//       ICD 终签清单）、§7（计数器 32b 回绕〔②-5〕、E6 仅标志不计数〔D-2026-12-07-17〕）；
//       doc/decision_log.md D-2026-12-07-13（E1~E6 两方向同拍合并 1 脉冲口径）、
//       D-2026-12-07-20（M9 C6 快照回读口 o_snap_cnt/o_snap_valid 对接 M10）；
//       doc/m9_gcm_cfg_cdc_rtl_selfcheck.md §1（C6 对接接口对齐基准）；
//       doc/m8_gcm_regs_rtl_selfcheck.md §1（i_err_pulse[5:0] 位序=E1..E6 提案接口）；
//       doc/naming_dictionary.md v1.7。
// 功能：
//   ① 错误信号汇总：加密/解密两方向 E1~E6 脉冲按位 OR 合并——D-13 口径（两方向同拍
//      同时报错合并 1 脉冲、计数少 1）→ o_err_pulse[5:0]（位序 E1..E6）→ M9 C7；
//      E7 聚合 o_err_any = 合并脉冲经 i_err_mask 屏蔽后按位取或（ERR_MASK 语义=错误
//      中断/聚合屏蔽〔ICD §7.1〕，不影响计数与 ERR_FLAG 置位）；
//   ② 32b 回绕计数器组（+1 自然回绕〔②-5〕，复位=0）：ENC_PKT / DEC_PKT / TAG_FAIL /
//      ERR_OVF / ERR_MIS / ERR_AAD0 / ERR_SID / PERF_BYTE——位序对齐 M9 C6 计数器组
//      （ENC/DEC/TAG_FAIL/OVF/MIS/AAD0/SID/PERF）与 ICD §7 冻结地址序（0x020~0x03C）；
//      E6 仅置标志不计数〔D-2026-12-07-17〕；计数器组 o_cnt_data → M9 i_cnt_data（C6 快照源）；
//   ③ C6 快照回读对接：消费 M9 o_snap_cnt/o_snap_valid（cfg 域）→ o_dbg_snap_cnt 保持
//      + o_dbg_snap_valid（观测语义归属 M10〔D-2026-12-07-20〕）；
//   ④ ILA 观测点预留：o_dbg_* debug 信号组（状态/计数/关键握手），清单见自审文档。
// 时钟/复位：clk_data 200MHz（①② 事件/计数逻辑）/ clk_cfg 100MHz（③ 快照接收）；
//       rst_data_n/rst_cfg_n 异步低有效；软复位经 M1 复位树并入 rst_*_n（C4），计数器
//       与粘滞标志随复位清零〔微架构 M10 检查清单：计数器复位=0、粘滞位复位清〕。
// CDC：本模块无新增跨域路径——i_snap_cnt/i_snap_valid 为 M9 C6 已完成同步的回读口
//       （cfg 域）；错误合并计数为 data 域内逻辑〔验证计划 §5 CDC 复核口径〕。
// 接口契约：
//   - i_err_pulse_enc/i_err_pulse_dec 位序 E1..E6 = bit[0..5]（对齐 M8 i_err_pulse）；
//   - o_err_pulse/o_enc_pkt_inc/o_dec_pkt_inc/o_perf_byte_add/o_cnt_data 与 M9 i_* 同名同宽；
//   - i_err_mask 对齐 M9 o_err_mask；i_cnt_freeze 对齐 M9 o_cnt_freeze（仅观测）；
//   - i_snap_cnt/i_snap_valid 对齐 M9 o_snap_cnt/o_snap_valid（CNT_NUM*32b / 1b，1 拍有效）；
//   - 同拍合并口径〔D-13〕：按位 OR；E1/E6 同拍双重报错（AAD>255B 契约〔R-5〕）不互相
//     合并——E1 计数、E6 仅标志，各自独立成立。
// =============================================================================
module gcm_err_obs
  import sm4_gcm_pkg::*;
#(
  parameter int CNT_NUM = 8   // C6 计数器快照组数（ENC/DEC/TAG_FAIL/OVF/MIS/AAD0/SID/PERF），
                              // 对齐 gcm_cfg_cdc 同名参数
) (
  // ---- 时钟/复位 ----
  input  logic                        clk_data,        // 数据域 200MHz
  input  logic                        rst_data_n,      // 异步低有效、同步释放（M1 复位树）
  input  logic                        clk_cfg,         // 配置域 100MHz（C6 快照接收）
  input  logic                        rst_cfg_n,       // 异步低有效、同步释放（M1 复位树）

  // ---- 错误脉冲输入（data 域，位序 E1..E6=bit[0..5]，高有效单拍脉冲）----
  input  logic [5:0]                  i_err_pulse_enc, // 加密方向 E1~E6 脉冲
  input  logic [5:0]                  i_err_pulse_dec, // 解密方向 E1~E6 脉冲

  // ---- 事件输入（data 域）----
  input  logic                        i_enc_pkt_inc,   // 加密方向完成包 +1 脉冲
  input  logic                        i_dec_pkt_inc,   // 解密方向完成包 +1 脉冲
  input  logic [7:0]                  i_perf_byte_enc, // 加密方向 M_AXIS 字节增量（0=无事件）
  input  logic [7:0]                  i_perf_byte_dec, // 解密方向 M_AXIS 字节增量（0=无事件）

  // ---- 观测/控制侧带（data 域，M9 输出对齐）----
  input  logic [5:0]                  i_err_mask,      // M9 o_err_mask（仅屏蔽 E7 聚合）
  input  logic                        i_cnt_freeze,    // M9 o_cnt_freeze（C6 捕获指示，1 拍，仅观测）

  // ---- C6 快照回读（cfg 域，M9 输出对齐〔D-2026-12-07-20〕）----
  input  logic [CNT_NUM*CNT32_W-1:0]  i_snap_cnt,      // M9 o_snap_cnt（快照数据）
  input  logic                        i_snap_valid,    // M9 o_snap_valid（1 拍有效）

  // ---- 事件/计数侧带 → M9（data 域，M9 i_* 同名同宽）----
  output logic [5:0]                  o_err_pulse,     // E1~E6 合并单脉冲〔D-13〕（C7）
  output logic                        o_err_any,       // E7 聚合脉冲（经 i_err_mask 屏蔽）
  output logic                        o_enc_pkt_inc,   // C7 完成包 +1（还原侧输入）
  output logic                        o_dec_pkt_inc,   // C7 完成包 +1（还原侧输入）
  output logic [7:0]                  o_perf_byte_add, // C7 字节增量（0=无事件）
  output logic [CNT_NUM*CNT32_W-1:0]  o_cnt_data,      // 计数器组 → M9 i_cnt_data（C6 快照源）

  // ---- ILA 观测预留（debug 信号组：状态/计数/关键握手）----
  output logic [5:0]                  o_dbg_err_flag,  // [状态] E1~E6 粘滞镜像（data 域，复位清）
  output logic                        o_dbg_cnt_freeze,// [关键握手] C6 捕获指示（data 域，寄存 1 拍）
  output logic                        o_dbg_snap_valid,// [关键握手] C6 快照有效（cfg 域，1 拍）
  output logic [CNT_NUM*CNT32_W-1:0]  o_dbg_snap_cnt   // [计数] C6 快照值保持（cfg 域）
);

  // ---- 错误位序常量（位序=E1..E6，对齐 M8 i_err_pulse〔提案接口〕）----
  localparam int E1_BIT = 0;  // 长度超限类
  localparam int E2_BIT = 1;  // 包长/TLAST 不一致
  localparam int E3_BIT = 2;  // 0 字节 AAD
  localparam int E4_BIT = 3;  // Tag 失败
  localparam int E5_BIT = 4;  // SID 越界
  localparam int E6_BIT = 5;  // 上游 err（仅标志不计数〔D-2026-12-07-17〕）

  // ---- 计数器组位序常量（对齐 M9 C6 计数器组与 ICD §7 地址序 0x020~0x03C）----
  localparam int CNT_IDX_ENC_PKT  = 0;  // ENC_PKT_CNT
  localparam int CNT_IDX_DEC_PKT  = 1;  // DEC_PKT_CNT
  localparam int CNT_IDX_TAG_FAIL = 2;  // TAG_FAIL_CNT
  localparam int CNT_IDX_ERR_OVF  = 3;  // ERR_OVF_CNT
  localparam int CNT_IDX_ERR_MIS  = 4;  // ERR_MIS_CNT
  localparam int CNT_IDX_ERR_AAD0 = 5;  // ERR_AAD0_CNT
  localparam int CNT_IDX_ERR_SID  = 6;  // ERR_SID_CNT
  localparam int CNT_IDX_PERF     = 7;  // PERF_BYTE_CNT

  // ===========================================================================
  // ① 错误信号汇总（D-13 合并口径）+ 事件寄存
  // ===========================================================================
  logic [5:0] w_err_merge;      // 两方向按位 OR 合并（同拍同错误类=1 脉冲〔D-13〕）
  logic [8:0] w_perf_sum;       // 两方向字节增量同拍和（9b 防截断；64B/拍/方向〔512b〕→ ≤128B）
  logic [7:0] w_perf_add;       // 归一增量（0=无事件；饱和 255 仅防御性，512b 通路下不可达）
  logic       w_err_any_next;   // E7 聚合（屏蔽后）

  always_comb begin
    w_err_merge    = i_err_pulse_enc | i_err_pulse_dec;
    w_perf_sum     = {1'b0, i_perf_byte_enc} + {1'b0, i_perf_byte_dec};
    w_perf_add     = (w_perf_sum > 9'd255) ? 8'd255 : w_perf_sum[7:0];
    w_err_any_next = |(w_err_merge & ~i_err_mask);
  end

  // 事件/合并脉冲寄存（单拍脉冲经寄存不丢事件；计数与输出同源同拍）
  logic [5:0] w_err_pulse_q;    // E1~E6 合并脉冲（寄存）
  logic       w_err_any_q;      // E7 聚合脉冲（寄存）
  logic       w_enc_pkt_inc_q;
  logic       w_dec_pkt_inc_q;
  logic [7:0] w_perf_add_q;
  logic       w_cnt_freeze_q;   // C6 捕获指示（寄存，仅观测）

  // ===========================================================================
  // ② 32b 回绕计数器组 + 粘滞标志（data 域）
  // ===========================================================================
  logic [CNT32_W-1:0] w_enc_pkt_cnt_q;
  logic [CNT32_W-1:0] w_dec_pkt_cnt_q;
  logic [CNT32_W-1:0] w_tag_fail_cnt_q;
  logic [CNT32_W-1:0] w_err_ovf_cnt_q;
  logic [CNT32_W-1:0] w_err_mis_cnt_q;
  logic [CNT32_W-1:0] w_err_aad0_cnt_q;
  logic [CNT32_W-1:0] w_err_sid_cnt_q;
  logic [CNT32_W-1:0] w_perf_byte_cnt_q;
  logic [5:0]         w_err_flag_q;    // E1~E6 粘滞（复位清；软件 W1C 落 M8 ERR_FLAG，本处为镜像）

  always_ff @(posedge clk_data or negedge rst_data_n) begin
    if (!rst_data_n) begin
      w_err_pulse_q     <= 6'd0;
      w_err_any_q       <= 1'b0;
      w_enc_pkt_inc_q   <= 1'b0;
      w_dec_pkt_inc_q   <= 1'b0;
      w_perf_add_q      <= 8'd0;
      w_cnt_freeze_q    <= 1'b0;
      w_err_flag_q      <= 6'd0;
      w_enc_pkt_cnt_q   <= {CNT32_W{1'b0}};
      w_dec_pkt_cnt_q   <= {CNT32_W{1'b0}};
      w_tag_fail_cnt_q  <= {CNT32_W{1'b0}};
      w_err_ovf_cnt_q   <= {CNT32_W{1'b0}};
      w_err_mis_cnt_q   <= {CNT32_W{1'b0}};
      w_err_aad0_cnt_q  <= {CNT32_W{1'b0}};
      w_err_sid_cnt_q   <= {CNT32_W{1'b0}};
      w_perf_byte_cnt_q <= {CNT32_W{1'b0}};
    end else begin
      // ---- 事件/合并脉冲寄存 ----
      w_err_pulse_q   <= w_err_merge;
      w_err_any_q     <= w_err_any_next;
      w_enc_pkt_inc_q <= i_enc_pkt_inc;
      w_dec_pkt_inc_q <= i_dec_pkt_inc;
      w_perf_add_q    <= w_perf_add;
      w_cnt_freeze_q  <= i_cnt_freeze;

      // ---- 粘滞标志（置位保持，仅复位清；E6 仅标志语义覆盖 bit5〔D-2026-12-07-17〕）----
      w_err_flag_q <= w_err_flag_q | w_err_merge;

      // ---- 计数器 +1 回绕〔②-5〕：0xFFFF_FFFF+1 -> 0x0000_0000，无饱和 ----
      if (w_enc_pkt_inc_q)                             w_enc_pkt_cnt_q   <= w_enc_pkt_cnt_q   + 32'd1;
      if (w_dec_pkt_inc_q)                             w_dec_pkt_cnt_q   <= w_dec_pkt_cnt_q   + 32'd1;
      if (w_err_pulse_q[E4_BIT])                       w_tag_fail_cnt_q  <= w_tag_fail_cnt_q  + 32'd1;
      if (w_err_pulse_q[E1_BIT])                       w_err_ovf_cnt_q   <= w_err_ovf_cnt_q   + 32'd1;
      if (w_err_pulse_q[E2_BIT])                       w_err_mis_cnt_q   <= w_err_mis_cnt_q   + 32'd1;
      if (w_err_pulse_q[E3_BIT])                       w_err_aad0_cnt_q  <= w_err_aad0_cnt_q  + 32'd1;
      if (w_err_pulse_q[E5_BIT])                       w_err_sid_cnt_q   <= w_err_sid_cnt_q   + 32'd1;
      // E6（w_err_pulse_q[E6_BIT]）：仅置标志不计数〔D-2026-12-07-17〕，ERR_UP_CNT 无冻结地址
      if (w_perf_add_q != 8'd0)                        w_perf_byte_cnt_q <= w_perf_byte_cnt_q + {24'd0, w_perf_add_q};
    end
  end

  // ---- 计数器组输出（位序对齐 M9 C6：[0]=ENC ... [7]=PERF；用索引常量显式装配防错位）----
  always_comb begin
    o_cnt_data = {(CNT_NUM*CNT32_W){1'b0}};
    o_cnt_data[CNT_IDX_ENC_PKT*CNT32_W  +: CNT32_W] = w_enc_pkt_cnt_q;
    o_cnt_data[CNT_IDX_DEC_PKT*CNT32_W  +: CNT32_W] = w_dec_pkt_cnt_q;
    o_cnt_data[CNT_IDX_TAG_FAIL*CNT32_W +: CNT32_W] = w_tag_fail_cnt_q;
    o_cnt_data[CNT_IDX_ERR_OVF*CNT32_W  +: CNT32_W] = w_err_ovf_cnt_q;
    o_cnt_data[CNT_IDX_ERR_MIS*CNT32_W  +: CNT32_W] = w_err_mis_cnt_q;
    o_cnt_data[CNT_IDX_ERR_AAD0*CNT32_W +: CNT32_W] = w_err_aad0_cnt_q;
    o_cnt_data[CNT_IDX_ERR_SID*CNT32_W  +: CNT32_W] = w_err_sid_cnt_q;
    o_cnt_data[CNT_IDX_PERF*CNT32_W     +: CNT32_W] = w_perf_byte_cnt_q;
  end

  // ---- 事件/合并脉冲输出 → M9 ----
  assign o_err_pulse     = w_err_pulse_q;
  assign o_err_any       = w_err_any_q;
  assign o_enc_pkt_inc   = w_enc_pkt_inc_q;
  assign o_dec_pkt_inc   = w_dec_pkt_inc_q;
  assign o_perf_byte_add = w_perf_add_q;

  // ---- ILA 观测预留（data 域部分）----
  assign o_dbg_err_flag   = w_err_flag_q;
  assign o_dbg_cnt_freeze = w_cnt_freeze_q;

  // ===========================================================================
  // ③ C6 快照回读对接（cfg 域：消费 M9 o_snap_cnt/o_snap_valid〔D-2026-12-07-20〕）
  //    快照值保持至下一次 snap_valid；读值一致性由 M9 C6 握手快照保证
  //    （TC-OBS-1 偏差=0），本模块只做观测保持，不回写、不清零。
  // ===========================================================================
  always_ff @(posedge clk_cfg or negedge rst_cfg_n) begin
    if (!rst_cfg_n) begin
      o_dbg_snap_valid <= 1'b0;
      o_dbg_snap_cnt   <= {(CNT_NUM*CNT32_W){1'b0}};
    end else begin
      o_dbg_snap_valid <= i_snap_valid;
      if (i_snap_valid) begin
        o_dbg_snap_cnt <= i_snap_cnt;
      end
    end
  end

endmodule : gcm_err_obs
