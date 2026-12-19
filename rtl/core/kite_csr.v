// =============================================================================
// kite_csr.v -- Zicsr register file, privilege state and trap logic
// -----------------------------------------------------------------------------
// Privilege modes : M (machine) and U (user).
// Trap model      : precise; every trap/mret is committed by the MEM stage.
// Interrupts      : MSI (CLINT msip), MTI (mtime >= mtimecmp), MEI (UART/ext).
// Custom          : UX/UD base-bounds windows that sandbox U-mode fetches and
//                   data accesses (a minimal PMP-like protection unit).
// =============================================================================
`timescale 1ns/1ps
`default_nettype none
`include "kite_defs.vh"

module kite_csr #(
    parameter [31:0] HART_ID = 32'd0
) (
    input  wire        clk,
    input  wire        rst,

    // CSR instruction port (MEM stage)
    input  wire        csr_en,       // valid CSR instruction committing (no trap)
    input  wire [11:0] csr_addr,
    input  wire [1:0]  csr_op,       // 01 RW, 10 RS, 11 RC
    input  wire        csr_wr,       // instruction actually writes (rs1/zimm != 0 or RW)
    input  wire [31:0] csr_src,
    output reg  [31:0] csr_rdata,
    output reg         csr_illegal,

    // trap / return
    input  wire        trap_take,
    input  wire [31:0] trap_cause,   // [31] = interrupt
    input  wire [31:0] trap_pc,
    input  wire [31:0] trap_val,
    input  wire        mret_take,
    output wire [31:0] trap_vector,  // where to jump for trap_cause
    output wire [31:0] mepc_out,

    // state outputs
    output reg  [1:0]  priv,
    output wire        irq_pending,
    output reg  [31:0] irq_cause,
    output wire [31:0] ux_base, ux_limit, ud_base, ud_limit,

    // events
    input  wire        irq_soft,
    input  wire        irq_timer,
    input  wire        irq_ext,
    input  wire [63:0] mtime,
    input  wire        retire,
    input  wire        ev_mispredict,
    input  wire        ev_hazard,
    input  wire        ev_divstall
);
    // ---------------- state ----------------
    reg        mstatus_mie, mstatus_mpie;
    reg [1:0]  mstatus_mpp;
    reg        mie_msie, mie_mtie, mie_meie;
    reg [31:0] mtvec, mscratch, mepc, mcause, mtval;
    reg [63:0] mcycle, minstret;
    reg [31:0] hpm3, hpm4, hpm5;
    reg [31:0] r_uxbase, r_uxlimit, r_udbase, r_udlimit;

    assign ux_base  = r_uxbase;
    assign ux_limit = r_uxlimit;
    assign ud_base  = r_udbase;
    assign ud_limit = r_udlimit;
    assign mepc_out = mepc;

    wire [31:0] mstatus = {19'd0, mstatus_mpp, 3'd0, mstatus_mpie, 3'd0, mstatus_mie, 3'd0};
    wire [31:0] mip     = {20'd0, irq_ext, 3'd0, irq_timer, 3'd0, irq_soft, 3'd0};
    wire [31:0] mie     = {20'd0, mie_meie, 3'd0, mie_mtie, 3'd0, mie_msie, 3'd0};
    localparam [31:0] MISA = 32'h4010_1100;   // RV32 I M U

    // ---------------- interrupts ----------------
    // In U-mode M-level interrupts are always enabled; in M-mode gated by MIE.
    wire global_ie = (priv == `PRIV_U) || mstatus_mie;
    wire [31:0] pend = mip & mie;
    assign irq_pending = global_ie && (pend != 32'd0);
    always @* begin
        if      (pend[11]) irq_cause = 32'h8000_000B;  // MEI
        else if (pend[3])  irq_cause = 32'h8000_0003;  // MSI
        else               irq_cause = 32'h8000_0007;  // MTI
    end

    // vectored mode (mtvec[1:0]==1) only for interrupts
    assign trap_vector = (mtvec[1:0] == 2'b01 && trap_cause[31])
                       ? {mtvec[31:2], 2'b00} + {trap_cause[29:0], 2'b00}
                       : {mtvec[31:2], 2'b00};

    // the instruction in WB this cycle is older than the CSR reader in MEM:
    // count it so minstret reads are architecturally exact
    wire [63:0] instret_now = minstret + {63'd0, retire};

    // ---------------- read / legality ----------------
    reg exists;
    always @* begin
        exists    = 1'b1;
        csr_rdata = 32'd0;
        case (csr_addr)
            `CSR_MSTATUS:   csr_rdata = mstatus;
            `CSR_MISA:      csr_rdata = MISA;
            `CSR_MIE:       csr_rdata = mie;
            `CSR_MTVEC:     csr_rdata = mtvec;
            `CSR_MCOUNTEREN:csr_rdata = 32'd0;
            `CSR_MSTATUSH:  csr_rdata = 32'd0;
            `CSR_MSCRATCH:  csr_rdata = mscratch;
            `CSR_MEPC:      csr_rdata = mepc;
            `CSR_MCAUSE:    csr_rdata = mcause;
            `CSR_MTVAL:     csr_rdata = mtval;
            `CSR_MIP:       csr_rdata = mip;
            `CSR_MCYCLE,   `CSR_CYCLE:    csr_rdata = mcycle[31:0];
            `CSR_MCYCLEH,  `CSR_CYCLEH:   csr_rdata = mcycle[63:32];
            `CSR_MINSTRET, `CSR_INSTRET:  csr_rdata = instret_now[31:0];
            `CSR_MINSTRETH,`CSR_INSTRETH: csr_rdata = instret_now[63:32];
            `CSR_TIME:      csr_rdata = mtime[31:0];
            `CSR_TIMEH:     csr_rdata = mtime[63:32];
            `CSR_MHPM3:     csr_rdata = hpm3;
            `CSR_MHPM4:     csr_rdata = hpm4;
            `CSR_MHPM5:     csr_rdata = hpm5;
            `CSR_MVENDORID, `CSR_MARCHID, `CSR_MIMPID: csr_rdata = 32'd0;
            `CSR_MHARTID:   csr_rdata = HART_ID;
            `CSR_UXBASE:    csr_rdata = r_uxbase;
            `CSR_UXLIMIT:   csr_rdata = r_uxlimit;
            `CSR_UDBASE:    csr_rdata = r_udbase;
            `CSR_UDLIMIT:   csr_rdata = r_udlimit;
            default:        exists = 1'b0;
        endcase
        // privilege check (addr[9:8] = lowest privilege allowed) and
        // read-only check (addr[11:10] == 2'b11)
        csr_illegal = !exists
                   || (csr_addr[9:8] > priv)
                   || (csr_wr && csr_addr[11:10] == 2'b11);
    end

    // new value for read-modify-write
    reg [31:0] wval;
    always @* begin
        case (csr_op)
            2'b01:   wval = csr_src;
            2'b10:   wval = csr_rdata | csr_src;
            default: wval = csr_rdata & ~csr_src;
        endcase
    end
    wire do_write = csr_en && csr_wr && !csr_illegal;

    // ---------------- sequential ----------------
    always @(posedge clk) begin
        if (rst) begin
            priv         <= `PRIV_M;
            mstatus_mie  <= 1'b0;
            mstatus_mpie <= 1'b0;
            mstatus_mpp  <= `PRIV_M;
            mie_msie     <= 1'b0;
            mie_mtie     <= 1'b0;
            mie_meie     <= 1'b0;
            mtvec        <= 32'd0;
            mscratch     <= 32'd0;
            mepc         <= 32'd0;
            mcause       <= 32'd0;
            mtval        <= 32'd0;
            mcycle       <= 64'd0;
            minstret     <= 64'd0;
            hpm3         <= 32'd0;
            hpm4         <= 32'd0;
            hpm5         <= 32'd0;
            r_uxbase     <= 32'd0;
            r_uxlimit    <= 32'd0;
            r_udbase     <= 32'd0;
            r_udlimit    <= 32'd0;
        end else begin
            // free-running counters (CSR writes below take priority)
            mcycle   <= mcycle + 64'd1;
            if (retire)        minstret <= minstret + 64'd1;
            if (ev_mispredict) hpm3 <= hpm3 + 32'd1;
            if (ev_hazard)     hpm4 <= hpm4 + 32'd1;
            if (ev_divstall)   hpm5 <= hpm5 + 32'd1;

            if (trap_take) begin
                mepc         <= {trap_pc[31:2], 2'b00};
                mcause       <= trap_cause;
                mtval        <= trap_val;
                mstatus_mpie <= mstatus_mie;
                mstatus_mie  <= 1'b0;
                mstatus_mpp  <= priv;
                priv         <= `PRIV_M;
            end else if (mret_take) begin
                priv         <= mstatus_mpp;
                mstatus_mie  <= mstatus_mpie;
                mstatus_mpie <= 1'b1;
                mstatus_mpp  <= `PRIV_U;
            end else if (do_write) begin
                case (csr_addr)
                    `CSR_MSTATUS: begin
                        mstatus_mie  <= wval[3];
                        mstatus_mpie <= wval[7];
                        mstatus_mpp  <= (wval[12:11] == `PRIV_U) ? `PRIV_U : `PRIV_M; // WARL
                    end
                    `CSR_MIE: begin
                        mie_msie <= wval[3];
                        mie_mtie <= wval[7];
                        mie_meie <= wval[11];
                    end
                    `CSR_MTVEC:     mtvec    <= {wval[31:2], 1'b0, wval[0]};
                    `CSR_MSCRATCH:  mscratch <= wval;
                    `CSR_MEPC:      mepc     <= {wval[31:2], 2'b00};
                    `CSR_MCAUSE:    mcause   <= wval;
                    `CSR_MTVAL:     mtval    <= wval;
                    `CSR_MCYCLE:    mcycle[31:0]    <= wval;
                    `CSR_MCYCLEH:   mcycle[63:32]   <= wval;
                    `CSR_MINSTRET:  minstret[31:0]  <= wval;
                    `CSR_MINSTRETH: minstret[63:32] <= wval;
                    `CSR_MHPM3:     hpm3 <= wval;
                    `CSR_MHPM4:     hpm4 <= wval;
                    `CSR_MHPM5:     hpm5 <= wval;
                    `CSR_UXBASE:    r_uxbase  <= wval;
                    `CSR_UXLIMIT:   r_uxlimit <= wval;
                    `CSR_UDBASE:    r_udbase  <= wval;
                    `CSR_UDLIMIT:   r_udlimit <= wval;
                    default: ;
                endcase
            end
        end
    end
endmodule
`default_nettype wire
