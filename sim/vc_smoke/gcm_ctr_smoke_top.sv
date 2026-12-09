// =============================================================================
// 文件：sim/vc_smoke/gcm_ctr_smoke_top.sv —— VC Formal smoke 自证属性（可删，不入正式）
// 用途：M4 gcm_ctr 最小 BMC smoke，验证 vcf 端到端（analyze→elaborate→prove→report）。
// 红线：只读 RTL，不修改；本文件不入 sim/filelist、regression.list（smoke 专用）。
// 属性口径（仅 smoke 自证，非 F1 正式属性集）：
//   S1 复位后有效输出清零；S2 o_ctr_valid 尾拍截断掩码低位连续（单调）；S3 状态互斥。
// =============================================================================
module gcm_ctr_smoke_top (
    input  logic        clk_data,
    input  logic        rst_data_n,
    input  logic [1:0]  i_iv_sid,
    input  logic [95:0] i_iv_init,
    input  logic        i_iv_wr,
    input  logic        i_pkt_start,
    input  logic [1:0]  i_sid,
    input  logic [35:0] i_payload_blocks,
    input  logic        i_blk_adv,
    input  logic        i_blk_last
);

    logic [127:0] o_j0;
    logic         o_j0_valid;
    logic [511:0] o_ctr_blocks;
    logic [3:0]   o_ctr_valid;
    logic [1:0]   o_sid;
    logic         o_err_len_overflow;

    // DUT（rtl/gcm_ctr/gcm_ctr.sv，只读例化，参数取模块缺省 STREAM_NUM=4 等）
    gcm_ctr u_dut (
        .clk_data           (clk_data),
        .rst_data_n         (rst_data_n),
        .i_iv_sid           (i_iv_sid),
        .i_iv_init          (i_iv_init),
        .i_iv_wr            (i_iv_wr),
        .i_pkt_start        (i_pkt_start),
        .i_sid              (i_sid),
        .i_payload_blocks   (i_payload_blocks),
        .i_blk_adv          (i_blk_adv),
        .i_blk_last         (i_blk_last),
        .o_j0               (o_j0),
        .o_j0_valid         (o_j0_valid),
        .o_ctr_blocks       (o_ctr_blocks),
        .o_ctr_valid        (o_ctr_valid),
        .o_sid              (o_sid),
        .o_err_len_overflow (o_err_len_overflow)
    );

    // ---- S1：复位期间有效输出全清零（o_ctr_valid 初值口径）----
    a_rst_valid_clr : assert property (@(posedge clk_data)
        !rst_data_n |-> ((o_ctr_valid == 4'b0) && !o_j0_valid && !o_err_len_overflow));

    // ---- S2：o_ctr_valid 低位连续（尾拍截断掩码单调：bit3→bit2→bit1→bit0）----
    a_mask_b1 : assert property (@(posedge clk_data) o_ctr_valid[1] |-> o_ctr_valid[0]);
    a_mask_b2 : assert property (@(posedge clk_data) o_ctr_valid[2] |-> o_ctr_valid[1]);
    a_mask_b3 : assert property (@(posedge clk_data) o_ctr_valid[3] |-> o_ctr_valid[2]);

    // ---- S3：J0 有效与 E1 超限脉冲互斥（状态互斥）----
    a_j0_err_excl : assert property (@(posedge clk_data)
        !(o_j0_valid && o_err_len_overflow));

endmodule : gcm_ctr_smoke_top
