// =============================================================================
// 文件：rtl/sm4_enc_core/sm4_enc_core.sv（一文件一模块）
// 模块：sm4_enc_core —— M3：SM4 加密轮函数流水（单方向实例，每拍 4 块，N=4 流）
// 依据：doc/microarch_v0.3.md §2 M3、§3.2（全展开 32 级）、§3.3（key-mux，U-C 轮密钥
//       BRAM 方案〔D-2026-12-07-1〕）、§3.4（E_K(J0) 空闲槽注入 R-6=方案①）；
//       R-M2-1 裁决=选项 B 改 M3 适配真 BRAM〔D-2026-12-07-7〕：本模块轮密钥接口由
//       i_rk_data 表式全并行改为**读出缓存 + 装载通道**（M2/M3 接口会签与装载时序契约
//       T-L1~T-L7 见 doc/m2_sm4_key_exp_rtl_selfcheck.md §7）；
//       GB/T 32907-2016（SM4 算法：S 盒、L 线性变换、32 轮 F 函数）；
//       tools/golden/vectors/sm4_block_kat_v0.txt（附录 A.1/A.2 KAT 比对基准）；
//       doc/naming_dictionary.md（词根表 v1.2，D-2026-12-07-4/5/6/7）。
// 功能：
//   1) 单块 128b SM4 加密轮函数，全展开 32 级流水、每级 1 轮（S 盒 → L → ⊕轮密钥），
//      级间 128b×4 lane 寄存，纯流水无状态机〔微架构 §2 M3〕；
//   2) 每拍并行 4 块（4 lane，512b 数据通路〔答 3.1〕），接口对齐 M4 的 4 块/拍调度
//      （i_blk_adv 推进、o_enc_blocks 4×128b，块布局与 M4 o_ctr_blocks 一致：
//       [0*128 +: 128] 为块 0，低块在低位）；
//   3) 每级轮密钥 4:1 选通（key-mux）：按该级流转 sid 从 4 流轮密钥中选通，
//      4 lane 共用一份选通结果〔微架构 §3.3〕；轮密钥由 M2 BRAM 经**装载通道**批量装入
//      本模块**读出缓存**（双缓冲 bank 寄存器缓存=原 i_rk_data 表式读口的替身，读出口
//      布局逐位一致；4:1 key-mux 每拍全选通结构不变〔D-2026-12-07-7〕）；
//   4) J0 空闲槽注入接口预留（R-6 方案①，M6 调度）：未接收数据拍可注入 i_j0_*，
//      33 拍后经 o_j0_* 回收 E_K(J0)（结果供 M5 Tag 掩码项）；
//   5) 解密复用：解密方向实例化同一模块，解密 = 轮密钥逆序〔标准〕，由装载地址倒序
//      实现（集成侧对 i_rk_load_addr 按位取反 = 31-addr，即微架构「轮密钥地址倒序」
//      口径），不改本模块数据通路〔微架构 §2 M3〕。
// 时钟/复位：clk_data 200MHz 单时钟域；rst_data_n 异步低有效、同步释放（释放点在 M1/M9）。
// 跨域：无。i_rk_load_*/i_rk_bank_sel 为 M2 的 clk_data 域信号，本模块内无跨时钟域。
// SM4 数值比对基准（GB/T 32907-2016 附录 A.1，KAT GB32907-A1）：
//   KEY = 0123456789abcdeffedcba9876543210，PT = 0123456789abcdeffedcba9876543210，
//   期望 CT = 681edf34d206965e86b3e94f536e4246（32 轮后输出字序反转）。
//   轮密钥对应关系：读出缓存第 (sid,k) 项 = 第 k 个轮密钥 RK[k]（k=0..31，装载地址=下标），
//   即 KAT 文件 RK 列表第 k+1 项（如 RK[0]=f12186f9 … RK[31]=9124a012）；
//   第 stage 级（1..32）使用 RK[stage-1]。
// 接口契约：
//   - 数据接收：i_blk_adv=1 且 i_blk_valid!=0 的拍为数据接收拍（1 拍 = 4 块）；
//   - J0 注入：非数据接收拍且 i_j0_valid=1 时注入（占用 lane0，其余 lane 置 0）；
//     同拍冲突数据优先，J0 顺延（M6 保持 i_j0_valid 直至注入）；
//   - 流水自由推进（每拍整条流水移位，无使能）；接收拍后 33 拍结果出现在输出
//     （级 0 输入捕获 1 拍 + 轮级 32 拍）；输出为末级寄存字序反转，纯布线；
//   - 轮密钥读出缓存须包内稳定：M2/M6 保证不换流换键中途变更（bank 翻转仅在该流
//     零在途时发生〔②-6〕，缓存只写非活跃 bank；时序契约 T-L1~T-L7 见会签表）；
//   - o_blk_valid=拍级数据有效（=o_enc_valid!=0）；J0 拍 o_blk_valid=0、o_j0_valid=1。
// KAT 比对基准（供 TB/自审）：KAT GB32907-A1，KEY/PT 同上 → CT=681edf34…4246；
//   迭代基准 A.2（ITER=1000000）→ 595298c7c6fd271f0402f804c33d3f66（M2/M3 联合回归用）。
// =============================================================================

module sm4_enc_core #(
    parameter int STREAM_NUM = 4,   // 流数 N=4〔②-22〕（沿用 sm4_gcm_pkg）
    parameter int SID_W      = 2,   // SID 位宽〔U-4 已签〕
    parameter int BLK_W      = 128, // SM4 分组块宽〔标准〕
    parameter int RK_W       = 32,  // 轮密钥位宽〔标准〕
    parameter int RK_NUM     = 32   // 轮数 = 轮密钥数 = 流水级数〔标准〕
) (
    input  logic                        clk_data,          // 数据域时钟 200MHz
    input  logic                        rst_data_n,        // 异步低有效、同步释放

    // ---- 轮密钥装载通道（M2→M3，读出缓存写口〔D-2026-12-07-7〕）----
    // 字自描述 {bank,sid,addr,data} + valid/ready 握手（批=每流 32 字，可分批）
    input  logic                        i_rk_load_valid,   // 装载字有效
    input  logic [SID_W-1:0]            i_rk_load_sid,     // 目标流
    input  logic                        i_rk_load_bank,    // 目标 bank（预装载侧）
    input  logic [4:0]                  i_rk_load_addr,    // 轮密钥下标 0..31
    input  logic [RK_W-1:0]             i_rk_load_data,    // RK[addr]
    output logic                        o_rk_load_ready,   // 缓存就绪（本版恒 1，预留反压）

    // ---- 活跃 bank 号（M2 寄存器直出，缓存读选通组合直用、不打拍〔会签 T-L3〕）----
    input  logic [STREAM_NUM-1:0]       i_rk_bank_sel,

    // ---- 数据块输入（4 块/拍，对接 M4 o_ctr_blocks/o_ctr_valid〔答 4.3〕）----
    input  logic                        i_blk_adv,         // 拍推进（M6 调度，1 拍 = 4 块）
    input  logic [4*BLK_W-1:0]          i_blk_data,        // 4×128b（[0*128 +: 128]=块 0）
    input  logic [3:0]                  i_blk_valid,       // 4 块有效掩码（尾拍截断）
    input  logic [SID_W-1:0]            i_sid,             // 随块流转

    // ---- J0 空闲槽注入（R-6 方案①〔D-2026-12-07-1〕，M6 调度）----
    input  logic [BLK_W-1:0]            i_j0_data,         // J0 块（占用 lane0）
    input  logic                        i_j0_valid,        // 电平保持直至被注入
    input  logic [SID_W-1:0]            i_j0_sid,

    // ---- 加密结果输出（4 块/拍）----
    output logic [4*BLK_W-1:0]          o_enc_blocks,      // 4×128b 密文（字序已反转）
    output logic [3:0]                  o_enc_valid,       // 4 块有效掩码（随块流转）
    output logic                        o_blk_valid,       // 拍级数据有效（=o_enc_valid!=0）
    output logic [SID_W-1:0]            o_sid,             // 随块流转

    // ---- E_K(J0) 结果回收（供 M5 Tag 掩码项）----
    output logic [BLK_W-1:0]            o_j0_enc,
    output logic                        o_j0_valid,
    output logic [SID_W-1:0]            o_j0_sid
);

    // =========================================================================
    // 常量（localparam 大写〔规则 §3〕）
    // =========================================================================
    // 本模块纯流水无状态机〔微架构 §2 M3〕，无 ST_ 状态常量。

    // =========================================================================
    // SM4 算法函数（GB/T 32907-2016；数值与标准附录 A.1 一致，KAT 交叉核对见
    // doc/m3_sm4_enc_core_rtl_selfcheck.md 附录 A）
    // =========================================================================

    // S 盒（8b→8b，case 行为级 ROM 推断〔微架构 §2 M3〕）
    function automatic logic [7:0] sm4_sbox(input logic [7:0] i_sbox_data);
        case (i_sbox_data)
        8'h00: sm4_sbox = 8'hD6;
        8'h01: sm4_sbox = 8'h90;
        8'h02: sm4_sbox = 8'hE9;
        8'h03: sm4_sbox = 8'hFE;
        8'h04: sm4_sbox = 8'hCC;
        8'h05: sm4_sbox = 8'hE1;
        8'h06: sm4_sbox = 8'h3D;
        8'h07: sm4_sbox = 8'hB7;
        8'h08: sm4_sbox = 8'h16;
        8'h09: sm4_sbox = 8'hB6;
        8'h0A: sm4_sbox = 8'h14;
        8'h0B: sm4_sbox = 8'hC2;
        8'h0C: sm4_sbox = 8'h28;
        8'h0D: sm4_sbox = 8'hFB;
        8'h0E: sm4_sbox = 8'h2C;
        8'h0F: sm4_sbox = 8'h05;

        8'h10: sm4_sbox = 8'h2B;
        8'h11: sm4_sbox = 8'h67;
        8'h12: sm4_sbox = 8'h9A;
        8'h13: sm4_sbox = 8'h76;
        8'h14: sm4_sbox = 8'h2A;
        8'h15: sm4_sbox = 8'hBE;
        8'h16: sm4_sbox = 8'h04;
        8'h17: sm4_sbox = 8'hC3;
        8'h18: sm4_sbox = 8'hAA;
        8'h19: sm4_sbox = 8'h44;
        8'h1A: sm4_sbox = 8'h13;
        8'h1B: sm4_sbox = 8'h26;
        8'h1C: sm4_sbox = 8'h49;
        8'h1D: sm4_sbox = 8'h86;
        8'h1E: sm4_sbox = 8'h06;
        8'h1F: sm4_sbox = 8'h99;

        8'h20: sm4_sbox = 8'h9C;
        8'h21: sm4_sbox = 8'h42;
        8'h22: sm4_sbox = 8'h50;
        8'h23: sm4_sbox = 8'hF4;
        8'h24: sm4_sbox = 8'h91;
        8'h25: sm4_sbox = 8'hEF;
        8'h26: sm4_sbox = 8'h98;
        8'h27: sm4_sbox = 8'h7A;
        8'h28: sm4_sbox = 8'h33;
        8'h29: sm4_sbox = 8'h54;
        8'h2A: sm4_sbox = 8'h0B;
        8'h2B: sm4_sbox = 8'h43;
        8'h2C: sm4_sbox = 8'hED;
        8'h2D: sm4_sbox = 8'hCF;
        8'h2E: sm4_sbox = 8'hAC;
        8'h2F: sm4_sbox = 8'h62;

        8'h30: sm4_sbox = 8'hE4;
        8'h31: sm4_sbox = 8'hB3;
        8'h32: sm4_sbox = 8'h1C;
        8'h33: sm4_sbox = 8'hA9;
        8'h34: sm4_sbox = 8'hC9;
        8'h35: sm4_sbox = 8'h08;
        8'h36: sm4_sbox = 8'hE8;
        8'h37: sm4_sbox = 8'h95;
        8'h38: sm4_sbox = 8'h80;
        8'h39: sm4_sbox = 8'hDF;
        8'h3A: sm4_sbox = 8'h94;
        8'h3B: sm4_sbox = 8'hFA;
        8'h3C: sm4_sbox = 8'h75;
        8'h3D: sm4_sbox = 8'h8F;
        8'h3E: sm4_sbox = 8'h3F;
        8'h3F: sm4_sbox = 8'hA6;

        8'h40: sm4_sbox = 8'h47;
        8'h41: sm4_sbox = 8'h07;
        8'h42: sm4_sbox = 8'hA7;
        8'h43: sm4_sbox = 8'hFC;
        8'h44: sm4_sbox = 8'hF3;
        8'h45: sm4_sbox = 8'h73;
        8'h46: sm4_sbox = 8'h17;
        8'h47: sm4_sbox = 8'hBA;
        8'h48: sm4_sbox = 8'h83;
        8'h49: sm4_sbox = 8'h59;
        8'h4A: sm4_sbox = 8'h3C;
        8'h4B: sm4_sbox = 8'h19;
        8'h4C: sm4_sbox = 8'hE6;
        8'h4D: sm4_sbox = 8'h85;
        8'h4E: sm4_sbox = 8'h4F;
        8'h4F: sm4_sbox = 8'hA8;

        8'h50: sm4_sbox = 8'h68;
        8'h51: sm4_sbox = 8'h6B;
        8'h52: sm4_sbox = 8'h81;
        8'h53: sm4_sbox = 8'hB2;
        8'h54: sm4_sbox = 8'h71;
        8'h55: sm4_sbox = 8'h64;
        8'h56: sm4_sbox = 8'hDA;
        8'h57: sm4_sbox = 8'h8B;
        8'h58: sm4_sbox = 8'hF8;
        8'h59: sm4_sbox = 8'hEB;
        8'h5A: sm4_sbox = 8'h0F;
        8'h5B: sm4_sbox = 8'h4B;
        8'h5C: sm4_sbox = 8'h70;
        8'h5D: sm4_sbox = 8'h56;
        8'h5E: sm4_sbox = 8'h9D;
        8'h5F: sm4_sbox = 8'h35;

        8'h60: sm4_sbox = 8'h1E;
        8'h61: sm4_sbox = 8'h24;
        8'h62: sm4_sbox = 8'h0E;
        8'h63: sm4_sbox = 8'h5E;
        8'h64: sm4_sbox = 8'h63;
        8'h65: sm4_sbox = 8'h58;
        8'h66: sm4_sbox = 8'hD1;
        8'h67: sm4_sbox = 8'hA2;
        8'h68: sm4_sbox = 8'h25;
        8'h69: sm4_sbox = 8'h22;
        8'h6A: sm4_sbox = 8'h7C;
        8'h6B: sm4_sbox = 8'h3B;
        8'h6C: sm4_sbox = 8'h01;
        8'h6D: sm4_sbox = 8'h21;
        8'h6E: sm4_sbox = 8'h78;
        8'h6F: sm4_sbox = 8'h87;

        8'h70: sm4_sbox = 8'hD4;
        8'h71: sm4_sbox = 8'h00;
        8'h72: sm4_sbox = 8'h46;
        8'h73: sm4_sbox = 8'h57;
        8'h74: sm4_sbox = 8'h9F;
        8'h75: sm4_sbox = 8'hD3;
        8'h76: sm4_sbox = 8'h27;
        8'h77: sm4_sbox = 8'h52;
        8'h78: sm4_sbox = 8'h4C;
        8'h79: sm4_sbox = 8'h36;
        8'h7A: sm4_sbox = 8'h02;
        8'h7B: sm4_sbox = 8'hE7;
        8'h7C: sm4_sbox = 8'hA0;
        8'h7D: sm4_sbox = 8'hC4;
        8'h7E: sm4_sbox = 8'hC8;
        8'h7F: sm4_sbox = 8'h9E;

        8'h80: sm4_sbox = 8'hEA;
        8'h81: sm4_sbox = 8'hBF;
        8'h82: sm4_sbox = 8'h8A;
        8'h83: sm4_sbox = 8'hD2;
        8'h84: sm4_sbox = 8'h40;
        8'h85: sm4_sbox = 8'hC7;
        8'h86: sm4_sbox = 8'h38;
        8'h87: sm4_sbox = 8'hB5;
        8'h88: sm4_sbox = 8'hA3;
        8'h89: sm4_sbox = 8'hF7;
        8'h8A: sm4_sbox = 8'hF2;
        8'h8B: sm4_sbox = 8'hCE;
        8'h8C: sm4_sbox = 8'hF9;
        8'h8D: sm4_sbox = 8'h61;
        8'h8E: sm4_sbox = 8'h15;
        8'h8F: sm4_sbox = 8'hA1;

        8'h90: sm4_sbox = 8'hE0;
        8'h91: sm4_sbox = 8'hAE;
        8'h92: sm4_sbox = 8'h5D;
        8'h93: sm4_sbox = 8'hA4;
        8'h94: sm4_sbox = 8'h9B;
        8'h95: sm4_sbox = 8'h34;
        8'h96: sm4_sbox = 8'h1A;
        8'h97: sm4_sbox = 8'h55;
        8'h98: sm4_sbox = 8'hAD;
        8'h99: sm4_sbox = 8'h93;
        8'h9A: sm4_sbox = 8'h32;
        8'h9B: sm4_sbox = 8'h30;
        8'h9C: sm4_sbox = 8'hF5;
        8'h9D: sm4_sbox = 8'h8C;
        8'h9E: sm4_sbox = 8'hB1;
        8'h9F: sm4_sbox = 8'hE3;

        8'hA0: sm4_sbox = 8'h1D;
        8'hA1: sm4_sbox = 8'hF6;
        8'hA2: sm4_sbox = 8'hE2;
        8'hA3: sm4_sbox = 8'h2E;
        8'hA4: sm4_sbox = 8'h82;
        8'hA5: sm4_sbox = 8'h66;
        8'hA6: sm4_sbox = 8'hCA;
        8'hA7: sm4_sbox = 8'h60;
        8'hA8: sm4_sbox = 8'hC0;
        8'hA9: sm4_sbox = 8'h29;
        8'hAA: sm4_sbox = 8'h23;
        8'hAB: sm4_sbox = 8'hAB;
        8'hAC: sm4_sbox = 8'h0D;
        8'hAD: sm4_sbox = 8'h53;
        8'hAE: sm4_sbox = 8'h4E;
        8'hAF: sm4_sbox = 8'h6F;

        8'hB0: sm4_sbox = 8'hD5;
        8'hB1: sm4_sbox = 8'hDB;
        8'hB2: sm4_sbox = 8'h37;
        8'hB3: sm4_sbox = 8'h45;
        8'hB4: sm4_sbox = 8'hDE;
        8'hB5: sm4_sbox = 8'hFD;
        8'hB6: sm4_sbox = 8'h8E;
        8'hB7: sm4_sbox = 8'h2F;
        8'hB8: sm4_sbox = 8'h03;
        8'hB9: sm4_sbox = 8'hFF;
        8'hBA: sm4_sbox = 8'h6A;
        8'hBB: sm4_sbox = 8'h72;
        8'hBC: sm4_sbox = 8'h6D;
        8'hBD: sm4_sbox = 8'h6C;
        8'hBE: sm4_sbox = 8'h5B;
        8'hBF: sm4_sbox = 8'h51;

        8'hC0: sm4_sbox = 8'h8D;
        8'hC1: sm4_sbox = 8'h1B;
        8'hC2: sm4_sbox = 8'hAF;
        8'hC3: sm4_sbox = 8'h92;
        8'hC4: sm4_sbox = 8'hBB;
        8'hC5: sm4_sbox = 8'hDD;
        8'hC6: sm4_sbox = 8'hBC;
        8'hC7: sm4_sbox = 8'h7F;
        8'hC8: sm4_sbox = 8'h11;
        8'hC9: sm4_sbox = 8'hD9;
        8'hCA: sm4_sbox = 8'h5C;
        8'hCB: sm4_sbox = 8'h41;
        8'hCC: sm4_sbox = 8'h1F;
        8'hCD: sm4_sbox = 8'h10;
        8'hCE: sm4_sbox = 8'h5A;
        8'hCF: sm4_sbox = 8'hD8;

        8'hD0: sm4_sbox = 8'h0A;
        8'hD1: sm4_sbox = 8'hC1;
        8'hD2: sm4_sbox = 8'h31;
        8'hD3: sm4_sbox = 8'h88;
        8'hD4: sm4_sbox = 8'hA5;
        8'hD5: sm4_sbox = 8'hCD;
        8'hD6: sm4_sbox = 8'h7B;
        8'hD7: sm4_sbox = 8'hBD;
        8'hD8: sm4_sbox = 8'h2D;
        8'hD9: sm4_sbox = 8'h74;
        8'hDA: sm4_sbox = 8'hD0;
        8'hDB: sm4_sbox = 8'h12;
        8'hDC: sm4_sbox = 8'hB8;
        8'hDD: sm4_sbox = 8'hE5;
        8'hDE: sm4_sbox = 8'hB4;
        8'hDF: sm4_sbox = 8'hB0;

        8'hE0: sm4_sbox = 8'h89;
        8'hE1: sm4_sbox = 8'h69;
        8'hE2: sm4_sbox = 8'h97;
        8'hE3: sm4_sbox = 8'h4A;
        8'hE4: sm4_sbox = 8'h0C;
        8'hE5: sm4_sbox = 8'h96;
        8'hE6: sm4_sbox = 8'h77;
        8'hE7: sm4_sbox = 8'h7E;
        8'hE8: sm4_sbox = 8'h65;
        8'hE9: sm4_sbox = 8'hB9;
        8'hEA: sm4_sbox = 8'hF1;
        8'hEB: sm4_sbox = 8'h09;
        8'hEC: sm4_sbox = 8'hC5;
        8'hED: sm4_sbox = 8'h6E;
        8'hEE: sm4_sbox = 8'hC6;
        8'hEF: sm4_sbox = 8'h84;

        8'hF0: sm4_sbox = 8'h18;
        8'hF1: sm4_sbox = 8'hF0;
        8'hF2: sm4_sbox = 8'h7D;
        8'hF3: sm4_sbox = 8'hEC;
        8'hF4: sm4_sbox = 8'h3A;
        8'hF5: sm4_sbox = 8'hDC;
        8'hF6: sm4_sbox = 8'h4D;
        8'hF7: sm4_sbox = 8'h20;
        8'hF8: sm4_sbox = 8'h79;
        8'hF9: sm4_sbox = 8'hEE;
        8'hFA: sm4_sbox = 8'h5F;
        8'hFB: sm4_sbox = 8'h3E;
        8'hFC: sm4_sbox = 8'hD7;
        8'hFD: sm4_sbox = 8'hCB;
        8'hFE: sm4_sbox = 8'h39;
        8'hFF: sm4_sbox = 8'h48;
        // case 256 项全覆盖；default 仅兜底防锁存（不可达）
        default: sm4_sbox = 8'h00;
        endcase
    endfunction

    // 线性变换 L（32b XOR 网约 2 层〔微架构 §2 M3〕）：
    // L(B) = B ^ rotl(B,2) ^ rotl(B,10) ^ rotl(B,18) ^ rotl(B,24)
    function automatic logic [31:0] sm4_lmat(input logic [31:0] i_lmat_data);
        logic [31:0] w_lmat_b;
        begin
            w_lmat_b = i_lmat_data;
            sm4_lmat = w_lmat_b
                     ^ {w_lmat_b[29:0], w_lmat_b[31:30]}   // rotl(B,2)
                     ^ {w_lmat_b[21:0], w_lmat_b[31:22]}   // rotl(B,10)
                     ^ {w_lmat_b[13:0], w_lmat_b[31:14]}   // rotl(B,18)
                     ^ {w_lmat_b[7:0],  w_lmat_b[31:8]};   // rotl(B,24)
        end
    endfunction

    // =========================================================================
    // 流水寄存器（w_ 前缀〔规则 §3〕）
    // 级 0 = 输入捕获；级 1..RK_NUM = 轮级（级 k 完成第 k 轮，用 RK[k-1]）
    // 块内布局：[127:96]=X0、[95:64]=X1、[63:32]=X2、[31:0]=X3（xreg0..xreg3）
    // =========================================================================
    logic [4*BLK_W-1:0] w_enc_blk   [0:RK_NUM]; // 4 lane 块状态
    logic [3:0]         w_enc_valid [0:RK_NUM]; // 4 块有效掩码（随块流转）
    logic [SID_W-1:0]   w_enc_sid   [0:RK_NUM]; // sid 随块流转（每级 2b〔§3.3〕）
    logic               w_enc_j0    [0:RK_NUM]; // J0 槽标记（结果路由）

    // 组合中间量（每轮级一份）
    logic [RK_W-1:0]    w_rk_select [1:RK_NUM]; // 每级轮密钥 4:1 选通结果（§3.3）
    logic [4*BLK_W-1:0] w_blk_next  [1:RK_NUM]; // 每级下一状态

    // =========================================================================
    // 轮密钥读出缓存〔D-2026-12-07-7〕：原 i_rk_data 表式读口的替身
    // 双缓冲 bank（bank0/bank1）× 流 × 轮寄存器缓存，阵列不复位（消费侧以 M2
    // o_rk_valid/KEY_VALID 门控〔ICD §7.2〕）；只写非活跃 bank（i_rk_load_bank），
    // 活跃 bank 由 i_rk_bank_sel 选通 → 包内稳定/包边界生效与改前逐拍一致〔T-L3/T-L4〕。
    // 4:1 key-mux 结构不变：w_rk_table 读出口布局与原 i_rk_data 逐位一致。
    // =========================================================================
    logic [RK_W-1:0]              w_rk_cache [0:1][0:STREAM_NUM-1][0:RK_NUM-1];
    logic [RK_NUM*STREAM_NUM*RK_W-1:0] w_rk_table; // 表式读出口（布局=原 i_rk_data）
    logic                         w_load_ready;    // 缓存写就绪（本版恒 1，预留反压）

    assign w_load_ready    = 1'b1;
    assign o_rk_load_ready = w_load_ready;

    // 装载写口（valid/ready 握手〔T-L1〕；地址自描述，支持批量/分批、乱序、倒序〔解密〕）
    always_ff @(posedge clk_data) begin
        if (i_rk_load_valid && w_load_ready) begin
            w_rk_cache[i_rk_load_bank][i_rk_load_sid][i_rk_load_addr] <= i_rk_load_data;
        end
    end

    // 表装配：[(k*STREAM_NUM+sid)*RK_W +: RK_W] = 活跃 bank 第 (sid,k) 项
    genvar tbl_sid;
    genvar tbl_k;
    generate
        for (tbl_sid = 0; tbl_sid < STREAM_NUM; tbl_sid++) begin : gen_rk_tbl_sid
            for (tbl_k = 0; tbl_k < RK_NUM; tbl_k++) begin : gen_rk_tbl_k
                assign w_rk_table[((tbl_k * STREAM_NUM + tbl_sid) * RK_W) +: RK_W]
                     = w_rk_cache[i_rk_bank_sel[tbl_sid]][tbl_sid][tbl_k];
            end
        end
    endgenerate

    // =========================================================================
    // 轮级组合逻辑（generate：每级 = 4:1 轮密钥选通 + 4 lane 轮函数）
    // 单级路径 = S 盒（2~3 级 LUT6）→ L（XOR 网 2 层）→ ⊕轮密钥，无跨级组合
    // =========================================================================
    generate
        for (genvar stage = 1; stage <= RK_NUM; stage++) begin : pipeline_stage

            logic [31:0] w_sbox_in;    // 进入 S 盒的 32b（X1^X2^X3^rk）
            logic [31:0] w_sbox_out;   // S 盒输出（4×8b）
            logic [31:0] w_xreg0;      // 轮变量 X0（xreg 词根〔词典 §4 追加行〕）
            logic [31:0] w_xreg1;
            logic [31:0] w_xreg2;
            logic [31:0] w_xreg3;
            logic [31:0] w_xreg_next;  // X4 = X0 ^ L(τ(X1^X2^X3^RK))

            // 轮密钥 4:1 选通（key-mux：按本级流转 sid，4 lane 共用〔§3.3〕；
            // 读出缓存 w_rk_table=原 i_rk_data 表式读口的替身，本结构不变〔D-2026-12-07-7〕；
            // 索引位宽显式化（32b 加法），消 R-M2-4 WIDTH 观察项）
            always_comb begin
                w_rk_select[stage] =
                    w_rk_table[((((stage - 1) * STREAM_NUM) + int'(w_enc_sid[stage-1])) * RK_W) +: RK_W];
            end

            // 4 lane 并行轮函数
            always_comb begin
                for (int unsigned lane = 0; lane < 4; lane++) begin
                    w_xreg0 = w_enc_blk[stage-1][lane*BLK_W + 96 +: 32];
                    w_xreg1 = w_enc_blk[stage-1][lane*BLK_W + 64 +: 32];
                    w_xreg2 = w_enc_blk[stage-1][lane*BLK_W + 32 +: 32];
                    w_xreg3 = w_enc_blk[stage-1][lane*BLK_W +  0 +: 32];
                    w_sbox_in  = w_xreg1 ^ w_xreg2 ^ w_xreg3 ^ w_rk_select[stage];
                    w_sbox_out = {sm4_sbox(w_sbox_in[31:24]),  // τ：4×S 盒
                                  sm4_sbox(w_sbox_in[23:16]),
                                  sm4_sbox(w_sbox_in[15:8]),
                                  sm4_sbox(w_sbox_in[7:0])};
                    w_xreg_next = w_xreg0 ^ sm4_lmat(w_sbox_out);
                    // 新状态 = (X1,X2,X3,X4)：左移一字，X4 入低位
                    w_blk_next[stage][lane*BLK_W +: BLK_W] =
                        {w_xreg1, w_xreg2, w_xreg3, w_xreg_next};
                end
            end
        end
    endgenerate

    // =========================================================================
    // 时序逻辑：流水寄存（异步低有效复位〔答 3.4〕，全流水统一复位）
    // =========================================================================
    always_ff @(posedge clk_data or negedge rst_data_n) begin
        if (!rst_data_n) begin
            for (int unsigned reset_stage = 0; reset_stage <= RK_NUM; reset_stage++) begin
                w_enc_blk[reset_stage]   <= '0;
                w_enc_valid[reset_stage] <= '0;
                w_enc_sid[reset_stage]   <= '0;
                w_enc_j0[reset_stage]    <= '0;
            end
        end
        else begin
            // 级 0：输入捕获（数据拍 > J0 槽 > 空泡，契约见文件头）
            if (i_blk_adv && (i_blk_valid != 4'b0)) begin
                w_enc_blk[0]   <= i_blk_data;
                w_enc_valid[0] <= i_blk_valid;
                w_enc_sid[0]   <= i_sid;
                w_enc_j0[0]    <= 1'b0;
            end
            else if (i_j0_valid) begin
                w_enc_blk[0]   <= {{(3*BLK_W){1'b0}}, i_j0_data}; // J0 占 lane0
                w_enc_valid[0] <= 4'b0;
                w_enc_sid[0]   <= i_j0_sid;
                w_enc_j0[0]    <= 1'b1;
            end
            else begin
                w_enc_blk[0]   <= '0;
                w_enc_valid[0] <= '0;
                w_enc_sid[0]   <= '0;
                w_enc_j0[0]    <= '0;
            end

            // 轮级 1..RK_NUM：每拍整条流水推进（纯流水无使能，sid/valid/j0 同拍流转）
            for (int unsigned flow_stage = 1; flow_stage <= RK_NUM; flow_stage++) begin
                w_enc_blk[flow_stage]   <= w_blk_next[flow_stage];
                w_enc_valid[flow_stage] <= w_enc_valid[flow_stage-1];
                w_enc_sid[flow_stage]   <= w_enc_sid[flow_stage-1];
                w_enc_j0[flow_stage]    <= w_enc_j0[flow_stage-1];
            end
        end
    end

    // =========================================================================
    // 输出级：末级寄存字序反转（标准：输出 = (X35,X34,X33,X32)），纯布线
    // =========================================================================
    always_comb begin
        for (int unsigned lane = 0; lane < 4; lane++) begin
            o_enc_blocks[lane*BLK_W +: BLK_W] = {
                w_enc_blk[RK_NUM][lane*BLK_W +  0 +: 32],   // X35
                w_enc_blk[RK_NUM][lane*BLK_W + 32 +: 32],   // X34
                w_enc_blk[RK_NUM][lane*BLK_W + 64 +: 32],   // X33
                w_enc_blk[RK_NUM][lane*BLK_W + 96 +: 32]    // X32
            };
        end
        o_enc_valid = w_enc_valid[RK_NUM];
        o_blk_valid = (w_enc_valid[RK_NUM] != 4'b0);
        o_sid       = w_enc_sid[RK_NUM];
        o_j0_enc    = {
            w_enc_blk[RK_NUM][ 0 +: 32],                    // X35（J0 槽占 lane0）
            w_enc_blk[RK_NUM][32 +: 32],                    // X34
            w_enc_blk[RK_NUM][64 +: 32],                    // X33
            w_enc_blk[RK_NUM][96 +: 32]                     // X32
        };
        o_j0_valid  = w_enc_j0[RK_NUM];
        o_j0_sid    = w_enc_sid[RK_NUM];
    end

endmodule
