// =============================================================================
// 文件：sim/vc_smoke/gcm_ctr_props.sv（VC Formal smoke 用 SVA 检查器，bind 挂载）
// 模块：gcm_ctr_props —— gcm_ctr（M4）最小属性集（只读 RTL，本文件不改 DUT）
//   P1 初值：复位被采样后下一拍 o_ctr_valid == 0（复位后初值）
//   P2 单调性：o_ctr_valid 掩码自 LSB 连续（0000/0001/0011/0111/1111），无空洞
//   C1 cover：BMC 内出现 4 块全有效，证明引擎确实探索到 ST_CTR_RUN
// =============================================================================
module gcm_ctr_props (
    input logic       clk_data,
    input logic       rst_data_n,
    input logic [3:0] o_ctr_valid
);
    // P1：复位后 o_ctr_valid 初值为 0（注：声明 create_reset 后工具约束 rst==1，
    //     本条前件永假呈 vacuous——留档展示该语义，F1~F8 属性勿再以 !rst 作前件）
    property p_valid_zero_after_reset;
        @(posedge clk_data) !rst_data_n |=> (o_ctr_valid == 4'b0000);
    endproperty
    a_valid_zero_after_reset : assert property (p_valid_zero_after_reset);

    // P1b：复位释放后初值为 0（$initstate = 复位后首个检查周期，非空真形式）
    property p_valid_zero_at_initstate;
        @(posedge clk_data) $initstate |-> (o_ctr_valid == 4'b0000);
    endproperty
    a_valid_zero_at_initstate : assert property (p_valid_zero_at_initstate);

    // P2：o_ctr_valid 单调掩码（低有效位连续，(v & (v+1)) == 0）
    property p_valid_mask_monotone;
        @(posedge clk_data) disable iff (!rst_data_n)
            ((o_ctr_valid & (o_ctr_valid + 4'd1)) == 4'd0);
    endproperty
    a_valid_mask_monotone : assert property (p_valid_mask_monotone);

    // C1：可达性见证（4 块全有效应可达）
    c_valid_full : cover property (@(posedge clk_data) o_ctr_valid == 4'b1111);
endmodule : gcm_ctr_props

bind gcm_ctr gcm_ctr_props u_gcm_ctr_props (
    .clk_data    (clk_data),
    .rst_data_n  (rst_data_n),
    .o_ctr_valid (o_ctr_valid)
);
