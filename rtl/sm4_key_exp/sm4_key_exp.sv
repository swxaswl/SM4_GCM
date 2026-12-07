// =============================================================================
// 文件：rtl/sm4_key_exp/sm4_key_exp.sv（一文件一模块）
// 模块：sm4_key_exp —— M2：SM4 密钥扩展与轮密钥存储/供给（全核共享 1 套，N=4 流）
// 依据：doc/microarch_v0.3.md §2 M2（U-C 轮密钥存储 BRAM 方案〔D-2026-12-07-1〕、双缓冲 bank、
//       状态机、②-6 包边界生效；R-M2-1 裁决=**选项 B 改 M3 适配真 BRAM**〔D-2026-12-07-7〕）；
//       GB/T 32907-2016（FK/CK、32 轮迭代密钥扩展、L′）；
//       rtl/sm4_enc_core/sm4_enc_core.sv 装载通道/读出缓存契约（M2/M3 接口会签基准，会签表
//       与装载时序契约 T-L1~T-L7 见 doc/m2_sm4_key_exp_rtl_selfcheck.md §7）；
//       寄存器契约（D-2026-12-07-1：每流密钥 128b 寄存器经 M8/M9 装载，本模块只定义
//       i_key_wr 装载接口，不实现 M8/M9）；doc/naming_dictionary.md（词根表 v1.2）。
// 功能：
//   1) SM4 密钥扩展（GB/T 32907-2016）：K[i+4] = K[i] ^ T′(K[i+1]^K[i+2]^K[i+3]^CK[i])，
//      T′ = L′∘τ（4×S 盒 + L′），RK[i] = K[i+4]，i=0..31；K[i] = MK[i]^FK[i] 初化；
//      迭代折叠 32 拍计算（换钥时重算〔微架构 §2 M2〕）；
//   2) 轮密钥存储：双缓冲 bank（bank0/bank1）× N=4 流 × RK_NUM=32 × 32b = 8kb，**真 BRAM
//      行为级推断**〔U-C 严格执行〕——简单双口 RAM 描述（口 A 写=密钥扩展、口 B 读=装载
//      通道），ram_style="block" 属性锁块 RAM 映射（属性非原语）、禁原语〔②-13〕；
//      换钥写非活跃 bank，旧 bank 继续供在途包〔②-6〕；
//   3) 密钥更新包边界生效：ST_KEY_COMMIT 仅在 i_ctx_idle[w_sid]=1（该流无在途包、
//      且本拍无新包启动）拍翻转 bank_sel，在途包按旧钥完成〔②-6 答〕；
//   4) 向 M3 供给经**轮密钥装载通道**（M2→M3〔D-2026-12-07-7〕）：新增 ST_KEY_LOAD 态
//      从 BRAM 非活跃 bank 读出 32 字批量装载进 M3 读出缓存（o_rk_load_{valid,sid,bank,
//      addr,data} 字自描述 + i_rk_load_ready 握手，支持批量/分批）；M3 读出缓存=原
//      i_rk_data 表式读口的替身，包内稳定/包边界生效语义不变（时序契约 T-L1~T-L7）；
//      o_rk_bank_sel[sid]=该流活跃 bank 号（M3 缓存读选通组合直用、不打拍〔T-L3〕）。
//      原 o_rk_data 全表并行读口**删除**（块 RAM 无 32 读口，R-M2-1 选项 B 改 M3 适配）。
// R-M2-3 补排（2026-12-07）：H=SM4_K(0^128) 供给在本模块实现——新增 ST_KEY_H_CALC 态
//   （EXPAND 后 32 拍迭代 SM4(0)，复用口 B 读通道读 RK，不动存储/装载结构），尾拍经
//   o_h_we/o_h_wdata/o_h_sid 送 M5；H²~H⁴ 预计算归 M5 内部（微架构 §2 M2 ③ 两可项
//   「复用 M5 乘法器 / 专用小型乘法器」按任务默认归属，M5 落地为专用小型乘法器）；
//   COMMIT 前固定等待 ≥ M5 H 幂预计算时长（w_h_wait_cnt=512 拍 > 384 拍，无新端口，
//   换钥低频吞吐无关〔T-L7 口径〕）；o_h_sid 为预留口组补齐属性（多流 H 归属必需）。
// 时钟/复位：clk_data 200MHz 单时钟域；rst_data_n 异步低有效、同步释放（释放点在 M1/M9）。
// 跨域：无。i_key_* 为 M9 握手落地后的 clk_data 域信号〔③-7 C1〕，o_key_ack 回程由 M9
//       双 FF 带回 cfg 域；本模块内无跨时钟域〔规则 §4.2/§4.4〕。
// 接口契约：
//   - 装载握手（C1 语义）：M9 保持 i_key_wr/i_key_data/i_key_sid 直至 o_key_ack；
//     o_key_ack 为 1 拍脉冲，仅在 ST_KEY_IDLE 且 i_key_wr=1 的拍接受并应答；
//     引擎忙（EXPAND/COMMIT）时无应答 → 请求在 M9 侧保持排队，不丢〔微架构 异常路径〕；
//   - 包内稳定性（M2/M3 会签）：M2/M3 两侧 bank 均「只写非活跃」；bank 翻转仅在
//     i_ctx_idle[sid]=1 的拍判定、下一拍生效（o_rk_bank_sel 寄存器直出、M3 缓存读选通
//     不打拍〔T-L3〕），且 i_ctx_idle=1 拍不含该流新包启动（M6 保证）；
//     故任意流的包在 M3 流水 33 拍驻留期内所读缓存该流切片不变〔T-L4〕；
//   - 新包用钥：i_ctx_idle=1 于 T 拍采样 → T+1 起 M3 缓存读出新钥（与改前 o_rk_data
//     逐拍一致）；此后新包最早 T+1 启动，其 M3 级 1 用钥 ≥T+2，落在新钥可见期
//     → 新包按新钥〔②-6 包边界生效〕；
//   - 装载时序契约 T-L1~T-L7（换钥全程 = EXPAND 32 拍 + LOAD 32 拍 + COMMIT 等待，
//     换钥低频、吞吐无关〔微架构 §2 M2〕）：详见自审清单 §7〔D-2026-12-07-7〕；
//   - o_rk_valid[sid]：该流密钥已装载并 commit（KEY_VALID 语义〔ICD §7.2 CTX_CTRL〕）；
//     复位后 0 = 写入未完成，轮密钥无效〔微架构 异常路径〕。
// SM4 数值核对基准（GB/T 32907-2016 附录 A.1，KAT GB32907-A1，详见
// doc/m2_sm4_key_exp_rtl_selfcheck.md 附录 A）：
//   MK = 0123456789abcdeffedcba9876543210 → RK[0]=f12186f9 … RK[31]=9124a012（32/32 全对）。
// =============================================================================

module sm4_key_exp #(
    parameter int STREAM_NUM = 4,   // 流数 N=4〔②-22〕（沿用 sm4_gcm_pkg）
    parameter int SID_W      = 2,   // SID 位宽〔U-4 已签〕
    parameter int KEY_W      = 128, // SM4 密钥位宽〔答 1.5〕
    parameter int BLK_W      = 128, // SM4/GCM 分组块宽〔标准〕
    parameter int RK_W       = 32,  // 轮密钥位宽〔标准〕
    parameter int RK_NUM     = 32   // 轮数 = 轮密钥数〔标准〕
) (
    input  logic                        clk_data,          // 数据域时钟 200MHz
    input  logic                        rst_data_n,        // 异步低有效、同步释放

    // ---- 密钥装载（M8/M9 装载通路，M9 握手落地 clk_data 域〔③-7 C1〕）----
    input  logic [SID_W-1:0]            i_key_sid,         // 目标流
    input  logic [KEY_W-1:0]            i_key_data,        // 密钥 MK（[127:96]=MK0 … [31:0]=MK3）
    input  logic                        i_key_wr,          // req（电平保持至 o_key_ack）
    output logic                        o_key_ack,         // ack（1 拍脉冲）

    // ---- 流上下文空闲（M6 包级 FSM，包边界判定〔微架构 §2 M2〕）----
    input  logic [STREAM_NUM-1:0]       i_ctx_idle,        // [sid]=1：该流无在途包且本拍无新包启动

    // ---- 轮密钥供给（装载通道 + 活跃 bank 号〔D-2026-12-07-7，R-M2-1 选项 B〕）----
    // 批 = 每流 32 字（bank=非活跃、addr=0..31）；valid/ready 字握手，valid 可间断（分批）
    output logic                        o_rk_load_valid,   // 装载字有效
    output logic [SID_W-1:0]            o_rk_load_sid,     // 目标流
    output logic                        o_rk_load_bank,    // 目标 bank（=写侧非活跃 bank）
    output logic [4:0]                  o_rk_load_addr,    // 轮密钥下标 0..31（解密逆序=集成侧地址倒序）
    output logic [RK_W-1:0]             o_rk_load_data,    // RK[addr]
    input  logic                        i_rk_load_ready,   // M3 缓存就绪（本版恒 1，预留反压）
    output logic [STREAM_NUM-1:0]       o_rk_bank_sel,     // 每流活跃 bank（M3 读选通，不打拍〔T-L3〕）
    output logic [STREAM_NUM-1:0]       o_rk_valid,        // 每流 KEY_VALID（已 commit）

    // ---- H 供给口（微架构 §2 M2 I/O 行 w_h_we/w_h_wdata；R-M2-3 补实现）----
    output logic                        o_h_we,            // H 写脉冲（1 拍，ST_KEY_H_CALC 尾拍）
    output logic [BLK_W-1:0]            o_h_wdata,         // H = SM4_K(0^128)
    output logic [SID_W-1:0]            o_h_sid            // 目标流（预留口组补齐属性）
);

    // =========================================================================
    // 常量（localparam 大写〔规则 §3〕；状态常量 ST_ 前缀，名取微架构 §2 M2 原文）
    // =========================================================================
    localparam logic [2:0] ST_KEY_IDLE   = 3'd0; // 空闲，等待 i_key_wr
    localparam logic [2:0] ST_KEY_EXPAND = 3'd1; // 32 拍迭代密钥扩展，写非活跃 bank
    localparam logic [2:0] ST_KEY_COMMIT = 3'd2; // 等包边界（i_ctx_idle）翻转 bank 生效
    localparam logic [2:0] ST_KEY_LOAD   = 3'd3; // 从 BRAM 非活跃 bank 读出经装载通道送 M3〔D-2026-12-07-7〕
    localparam logic [2:0] ST_KEY_H_CALC = 3'd4; // H=SM4_K(0^128)：SM4(0) 32 拍迭代〔R-M2-3〕

    // FK 系统参数〔GB/T 32907-2016〕
    localparam logic [31:0] FK0 = 32'hA3B1_BAC6;
    localparam logic [31:0] FK1 = 32'h56AA_3350;
    localparam logic [31:0] FK2 = 32'h677D_9197;
    localparam logic [31:0] FK3 = 32'hB270_22DC;

    // =========================================================================
    // SM4 密钥扩展算法函数（GB/T 32907-2016；S 盒/lmat 为模块内局部函数，与 M3 同模式
    // ——sm4_gcm_pkg 冻结零触碰〔红线〕，上提留 pkg 变更窗口统一裁决〔M3 自审遗留 4〕）
    // =========================================================================

    // S 盒（8b→8b，case 行为级 ROM 推断〔微架构 §2 M2〕；表与 M3 sm4_enc_core 逐字节
    // 同源，数值=GB/T 32907-2016 表 1）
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
        default: sm4_sbox = 8'h00;
        endcase
    endfunction : sm4_sbox

    // L′ 线性变换（密钥扩展用，GB/T 32907-2016）：B ^ (B<<<13) ^ (B<<<23)
    // （与轮函数 L 的 4 项旋转 (2,10,18,24) 区分；基准=GmSSL 3.2.0 src/sm4.c L32_ 宏）
    function automatic logic [31:0] sm4_lmat_key(input logic [31:0] i_lmat_key_data);
        sm4_lmat_key = i_lmat_key_data
                     ^ (i_lmat_key_data << 13 | i_lmat_key_data >> 19)
                     ^ (i_lmat_key_data << 23 | i_lmat_key_data >>  9);
    endfunction : sm4_lmat_key

    // 加密轮线性变换 L（GB/T 32907-2016；仅 ST_KEY_H_CALC 的 SM4(0) 用，与 L′ 不同）
    function automatic logic [31:0] sm4_lmat_enc(input logic [31:0] i_lmat_enc_data);
        sm4_lmat_enc = i_lmat_enc_data
                     ^ (i_lmat_enc_data <<  2 | i_lmat_enc_data >> 30)
                     ^ (i_lmat_enc_data << 10 | i_lmat_enc_data >> 22)
                     ^ (i_lmat_enc_data << 18 | i_lmat_enc_data >> 14)
                     ^ (i_lmat_enc_data << 24 | i_lmat_enc_data >>  8);
    endfunction : sm4_lmat_enc

    // CK 常数（GB/T 32907-2016）：CK[i] 字节 c_{i,j} = (4*i+j)*7 mod 256，j=0..3 为
    // 高位字节→低位字节；如 CK[0]=00070e15、CK[31]=646b7279（自审附录 A 核对）
    function automatic logic [31:0] sm4_ck(input logic [5:0] i_ck_idx);
        int w_ck_idx;
        w_ck_idx = int'(i_ck_idx);
        sm4_ck = { 8'(7 * ((4 * w_ck_idx) + 0)),
                   8'(7 * ((4 * w_ck_idx) + 1)),
                   8'(7 * ((4 * w_ck_idx) + 2)),
                   8'(7 * ((4 * w_ck_idx) + 3)) };
    endfunction : sm4_ck

    // =========================================================================
    // 内部寄存器/线网（w_ 前缀〔规则 §3〕）
    // =========================================================================
    logic [2:0]              w_state;
    logic [SID_W-1:0]        w_sid;          // 本次换钥目标流
    logic [RK_W-1:0]         w_key_w0;       // K[i]   迭代寄存器
    logic [RK_W-1:0]         w_key_w1;       // K[i+1]
    logic [RK_W-1:0]         w_key_w2;       // K[i+2]
    logic [RK_W-1:0]         w_key_w3;       // K[i+3]
    logic [4:0]              w_exp_cnt;      // 迭代轮号 0..31（cnt 词根〔词典〕）

    // 轮密钥存储：双缓冲 bank × 流 × 轮〔微架构 §2 M2；②-6 在途包按旧钥〕。
    // **真 BRAM 行为级推断**〔U-C，D-2026-12-07-1/7 严格执行〕：简单双口 RAM（口 A 写=
    // 密钥扩展、口 B 读=装载通道），ram_style="block" 属性锁块 RAM 映射（属性非原语
    // 〔②-13〕），写口/读口各独立 always_ff、无原语例化；地址 {bank, sid, rk_idx}
    // （1+SID_W+5=8b，2×4×32=256 行 ×32b=8kb）；阵列内容不复位（复位后 o_rk_valid=0
    // 无效〔微架构 异常路径〕）。
    (* ram_style = "block" *) logic [RK_W-1:0] w_rk_ram [0:2*STREAM_NUM*RK_NUM-1];

    logic [STREAM_NUM-1:0]   w_bank_sel;              // 每流活跃 bank（0/1），直出 o_rk_bank_sel
    logic [STREAM_NUM-1:0]   w_rk_valid_r;            // 每流 KEY_VALID

    // 密钥扩展写端口（微架构 §2 M2 I/O 行 w_rk_wdata/w_rk_waddr/w_rk_we 组织落实；
    // 行宽取 RK_W=32b/行——M3 契约每流每轮 32b〔会签〕，见 R-M2-2 勘误口径）
    logic [RK_W-1:0]         w_rk_wdata;
    logic [4:0]              w_rk_waddr;
    logic                    w_rk_we;
    logic [SID_W-1:0]        w_rk_wsid;
    logic                    w_rk_wbank;              // 非活跃 bank（预写侧）
    logic [1+SID_W+5-1:0]    w_rk_wfull;              // BRAM 口 A 写地址 {bank,sid,addr}

    // 装载通道读端口（BRAM 口 B）+ 发射控制（valid/ready 源端模式〔T-L1/T-L7〕）
    logic                    w_rk_ren;
    logic [1+SID_W+5-1:0]    w_rk_raddr;              // {bank,sid,addr}
    logic [RK_W-1:0]         w_rk_rdata;              // BRAM 读数据寄存（不复位=输出寄存推断）
    logic [5:0]              w_ld_cnt;                // 读请求发射计数 0..RK_NUM
    logic                    w_ld_valid_r;            // 读出寄存持有待发送字
    logic                    w_ld_issue;              // 本拍发新读请求
    logic                    w_ld_done;               // 批完成（计数到顶且无未发字）
    logic [SID_W-1:0]        w_ld_sid_r;              // 与 rdata 对齐的自描述字段
    logic                    w_ld_bank_r;
    logic [4:0]              w_ld_addr_r;

    // 本轮轮密钥 RK[i] = K[i+4]（组合）
    logic [RK_W-1:0]         w_key_x;                 // K[i+1]^K[i+2]^K[i+3]^CK[i]
    logic [RK_W-1:0]         w_tau_out;               // τ(·)：4×S 盒
    logic [RK_W-1:0]         w_rk_next;               // K[i] ^ L′(τ(·))

    // ---- H=SM4_K(0^128) 计算（R-M2-3 补实现）：SM4(0) 32 拍迭代，复用口 B 读通道 ----
    logic [RK_W-1:0]         w_h_x0;                  // SM4(0) 轮变量 X[i]（32b 轮变量
    logic [RK_W-1:0]         w_h_x1;                  //  命名沿 w_key_x 风格，见自审命名维）
    logic [RK_W-1:0]         w_h_x2;
    logic [RK_W-1:0]         w_h_x3;
    logic [5:0]              w_h_cnt;                 // 轮号/读地址 0..33
    logic [RK_W-1:0]         w_h_x;                   // X[i+1]^X[i+2]^X[i+3]^RK[i]
    logic [RK_W-1:0]         w_h_tau;                 // τ(·)：4×S 盒
    logic [RK_W-1:0]         w_h_t;                   // L(τ(·))
    logic [RK_W-1:0]         w_h_xn;                  // X[i] ^ T(·) = X[i+4]
    logic                    w_h_rd;                  // 口 B 读请求（H 计算侧）
    logic                    w_h_run;                 // 本拍应用 1 轮
    logic [9:0]              w_h_wait_cnt;            // COMMIT 前固定等待（M5 H 幂预计算）

    // =========================================================================
    // 组合逻辑：T′ 迭代步（4×S 盒 + L′〔微架构 §2 M2〕）
    // =========================================================================
    always_comb begin
        w_key_x   = w_key_w1 ^ w_key_w2 ^ w_key_w3 ^ sm4_ck({1'b0, w_exp_cnt});
        w_tau_out = { sm4_sbox(w_key_x[31:24]),
                      sm4_sbox(w_key_x[23:16]),
                      sm4_sbox(w_key_x[15: 8]),
                      sm4_sbox(w_key_x[ 7: 0]) };
        w_rk_next = w_key_w0 ^ sm4_lmat_key(w_tau_out);

        w_rk_wdata = w_rk_next;
        w_rk_waddr = w_exp_cnt;
        w_rk_we    = (w_state == ST_KEY_EXPAND);
        w_rk_wsid  = w_sid;
        w_rk_wbank = ~w_bank_sel[w_sid];
        w_rk_wfull = {w_rk_wbank, w_rk_wsid, w_rk_waddr};

        // 装载发射（valid/ready 源端模式〔T-L1〕）：读出寄存空闲或本拍被接收才发新读请求
        w_ld_issue = (w_state == ST_KEY_LOAD) && (w_ld_cnt != 6'(RK_NUM))
                     && (!w_ld_valid_r || i_rk_load_ready);
        // H 计算侧读口（复用口 B 读通道，不动存储/装载结构〔R-M2-3 最小改动〕）
        w_h_rd     = (w_state == ST_KEY_H_CALC) && (w_h_cnt < 6'(RK_NUM));
        w_h_run    = (w_state == ST_KEY_H_CALC) && (w_h_cnt != 6'd0) && (w_h_cnt <= 6'(RK_NUM));
        w_h_x      = w_h_x1 ^ w_h_x2 ^ w_h_x3 ^ w_rk_rdata;
        w_h_tau    = { sm4_sbox(w_h_x[31:24]),
                       sm4_sbox(w_h_x[23:16]),
                       sm4_sbox(w_h_x[15: 8]),
                       sm4_sbox(w_h_x[ 7: 0]) };
        w_h_t      = sm4_lmat_enc(w_h_tau);
        w_h_xn     = w_h_x0 ^ w_h_t;
        w_rk_ren   = w_ld_issue | w_h_rd;
        w_rk_raddr = w_ld_issue ? {~w_bank_sel[w_sid], w_sid, w_ld_cnt[4:0]}
                                : {~w_bank_sel[w_sid], w_sid, w_h_cnt[4:0]};
        // 批完成〔T-L2〕：32 字全部发完且无未接收字 → 方可进 COMMIT 翻转
        w_ld_done  = (w_state == ST_KEY_LOAD) && (w_ld_cnt == 6'(RK_NUM))
                     && (!w_ld_valid_r || i_rk_load_ready);
    end

    // =========================================================================
    // BRAM 口 A 写（密钥扩展）：行为级推断、无复位（BRAM 写口，内容由装载流程重建）
    // =========================================================================
    always_ff @(posedge clk_data) begin
        if (w_rk_we) begin
            w_rk_ram[w_rk_wfull] <= w_rk_wdata;
        end
    end

    // =========================================================================
    // BRAM 口 B 读（装载通道）：读使能 + 读数据寄存（不复位=BRAM 输出寄存推断）
    // =========================================================================
    always_ff @(posedge clk_data) begin
        if (w_rk_ren) begin
            w_rk_rdata <= w_rk_ram[w_rk_raddr];
        end
    end

    // =========================================================================
    // 装载通道发射寄存（与 w_rk_rdata 对齐；w_ld_valid_r 复位 0）
    // =========================================================================
    always_ff @(posedge clk_data or negedge rst_data_n) begin
        if (!rst_data_n) begin
            w_ld_cnt     <= '0;
            w_ld_valid_r <= 1'b0;
            w_ld_sid_r   <= '0;
            w_ld_bank_r  <= 1'b0;
            w_ld_addr_r  <= '0;
        end
        else if (w_state == ST_KEY_IDLE) begin
            w_ld_cnt     <= '0;      // 每换钥批清零（IDLE 期间保持 0，单一驱动〔规则 §4.7〕）
            w_ld_valid_r <= 1'b0;
        end
        else if (w_ld_issue) begin
            w_ld_cnt     <= w_ld_cnt + 6'd1;
            w_ld_valid_r <= 1'b1;
            w_ld_sid_r   <= w_sid;
            w_ld_bank_r  <= ~w_bank_sel[w_sid];
            w_ld_addr_r  <= w_ld_cnt[4:0];
        end
        else if (i_rk_load_ready) begin
            w_ld_valid_r <= 1'b0;
        end
    end

    // =========================================================================
    // 时序逻辑：状态机 + 迭代寄存（异步低有效复位〔答 3.4〕；RAM 写口独立，见上）
    // =========================================================================
    always_ff @(posedge clk_data or negedge rst_data_n) begin
        if (!rst_data_n) begin
            w_state      <= ST_KEY_IDLE;
            w_sid        <= '0;
            w_key_w0     <= '0;
            w_key_w1     <= '0;
            w_key_w2     <= '0;
            w_key_w3     <= '0;
            w_exp_cnt    <= '0;
            w_rk_valid_r <= '0;
            o_key_ack    <= 1'b0;
            o_h_we       <= 1'b0;
            o_h_wdata    <= '0;
            o_h_sid      <= '0;
            w_h_x0       <= '0;
            w_h_x1       <= '0;
            w_h_x2       <= '0;
            w_h_x3       <= '0;
            w_h_cnt      <= '0;
            w_h_wait_cnt <= '0;
            w_bank_sel   <= '0;
        end
        else begin
            o_key_ack <= 1'b0; // 默认：ack 为 1 拍脉冲
            o_h_we    <= 1'b0; // 默认：h_we 为 1 拍脉冲
            if (w_h_wait_cnt != 10'd0)
                w_h_wait_cnt <= w_h_wait_cnt - 10'd1;

            case (w_state)
                // ---------------------------------------------------------
                ST_KEY_IDLE: begin
                    // C1 握手：M9 保持 req 直至 ack；忙时无应答→排队不丢〔异常路径〕
                    if (i_key_wr) begin
                        w_key_w0  <= i_key_data[127:96] ^ FK0; // K[0]=MK0^FK0
                        w_key_w1  <= i_key_data[ 95:64] ^ FK1;
                        w_key_w2  <= i_key_data[ 63:32] ^ FK2;
                        w_key_w3  <= i_key_data[ 31: 0] ^ FK3;
                        w_sid     <= i_key_sid;
                        w_exp_cnt <= '0;
                        o_key_ack <= 1'b1;
                        w_state   <= ST_KEY_EXPAND;
                    end
                end

                // ---------------------------------------------------------
                ST_KEY_EXPAND: begin
                    // 迭代步：RK[i] 经 BRAM 口 A 写非活跃 bank（独立 RAM 写块，见上），
                    // K 寄存器推进（换钥时重算〔微架构〕）
                    w_key_w0 <= w_key_w1;
                    w_key_w1 <= w_key_w2;
                    w_key_w2 <= w_key_w3;
                    w_key_w3 <= w_rk_next;
                    if (w_exp_cnt == 5'(RK_NUM - 1)) begin
                        w_h_x0 <= '0;             // SM4(0) 初化 X0..X3 = 0^128
                        w_h_x1 <= '0;
                        w_h_x2 <= '0;
                        w_h_x3 <= '0;
                        w_h_cnt <= '0;
                        w_state <= ST_KEY_H_CALC;
                    end
                    else begin
                        w_exp_cnt <= w_exp_cnt + 5'd1;
                    end
                end

                // ---------------------------------------------------------
                ST_KEY_H_CALC: begin
                    // H=SM4_K(0^128)〔标准，R-M2-3〕：SM4(0) 32 轮迭代（口 B 读 RK[i]，
                    // 读延迟 1 拍对齐：cnt=i 发读、cnt=i+1 应用第 i 轮）；
                    // 输出变换 R=(X35,X34,X33,X32)；尾拍经 o_h_* 送 M5（H²~H⁴ 归 M5）
                    if (w_h_run) begin
                        w_h_x0 <= w_h_x1;
                        w_h_x1 <= w_h_x2;
                        w_h_x2 <= w_h_x3;
                        w_h_x3 <= w_h_xn;
                    end
                    if (w_h_cnt == 6'(RK_NUM + 1)) begin
                        o_h_we       <= 1'b1;
                        o_h_wdata    <= {w_h_x3, w_h_x2, w_h_x1, w_h_x0};
                        o_h_sid      <= w_sid;
                        w_h_wait_cnt <= 10'd512;   // M5 H 幂预计算 ~384 拍，留裕量
                        w_h_cnt      <= '0;
                        w_state      <= ST_KEY_LOAD;
                    end
                    else begin
                        w_h_cnt <= w_h_cnt + 6'd1;
                    end
                end

                // ---------------------------------------------------------
                ST_KEY_LOAD: begin
                    // 轮密钥批量装载〔D-2026-12-07-7〕：BRAM 非活跃 bank → M3 读出缓存
                    // （字自描述 + valid/ready 握手，支持分批〔T-L1〕）；
                    // 32 字全部握手完成才进 COMMIT〔T-L2〕→ 翻转前 M3 预装载 bank 必然完整
                    if (w_ld_done) begin
                        w_state <= ST_KEY_COMMIT;
                    end
                end

                // ---------------------------------------------------------
                ST_KEY_COMMIT: begin
                    // 包边界生效〔②-6 答〕：仅在该流无在途包、且 M5 H 幂预计算完成
                    // （w_h_wait_cnt 见底）的拍翻转 bank_sel；在途包继续读旧 bank（旧钥）
                    // 完成，新包自下一拍起读新 bank
                    if (i_ctx_idle[w_sid] && (w_h_wait_cnt == 10'd0)) begin
                        w_bank_sel[w_sid]  <= ~w_bank_sel[w_sid];
                        w_rk_valid_r[w_sid] <= 1'b1;
                        w_state            <= ST_KEY_IDLE;
                    end
                end

                // ---------------------------------------------------------
                default: begin
                    w_state <= ST_KEY_IDLE;
                end
            endcase
        end
    end

    // =========================================================================
    // 装载通道输出装配（M2/M3 接口会签〔D-2026-12-07-7〕；全表并行读口已删除，
    // 由 M3 读出缓存替身承担，布局/时序契约见自审清单 §7）
    // =========================================================================
    assign o_rk_load_valid = w_ld_valid_r;
    assign o_rk_load_sid   = w_ld_sid_r;
    assign o_rk_load_bank  = w_ld_bank_r;
    assign o_rk_load_addr  = w_ld_addr_r;
    assign o_rk_load_data  = w_rk_rdata;
    assign o_rk_bank_sel   = w_bank_sel;

    assign o_rk_valid = w_rk_valid_r;
    // H 供给口（R-M2-3 补实现）：o_h_we/o_h_wdata/o_h_sid 为寄存器输出，
    // 1 拍脉冲于 ST_KEY_H_CALC 尾拍（H=SM4_K(0^128)），供 M5 预计算 H²~H⁴

endmodule : sm4_key_exp
