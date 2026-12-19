// =============================================================================
// kite_bpu.v -- branch prediction unit
//   Direct-mapped Branch Target Buffer with a 2-bit saturating counter per
//   entry. Looked up in IF with the fetch PC; trained in EX when the real
//   outcome is known. Unconditional jumps (JAL/JALR) are always predicted
//   taken on a BTB hit. With ENABLE=0 the core falls back to static
//   "predict not-taken".
// =============================================================================
`timescale 1ns/1ps
`default_nettype none

module kite_bpu #(
    parameter ENABLE    = 1,
    parameter IDX_BITS  = 6          // 64 entries
) (
    input  wire        clk,
    input  wire        rst,
    // lookup (IF)
    input  wire [31:0] pc,
    output wire        pred_taken,
    output wire [31:0] pred_target,
    // update (EX)
    input  wire        upd_en,
    input  wire [31:0] upd_pc,
    input  wire        upd_jump,     // JAL/JALR
    input  wire        upd_taken,
    input  wire [31:0] upd_target
);
    localparam N        = 1 << IDX_BITS;
    localparam TAG_BITS = 30 - IDX_BITS;

    generate if (ENABLE) begin : g_bp
        reg                 valid  [0:N-1];
        reg [TAG_BITS-1:0]  tag    [0:N-1];
        reg [29:0]          target [0:N-1];
        reg [1:0]           ctr    [0:N-1];
        reg                 jump   [0:N-1];

        wire [IDX_BITS-1:0] idx  = pc[IDX_BITS+1:2];
        wire [IDX_BITS-1:0] uidx = upd_pc[IDX_BITS+1:2];
        wire hit = valid[idx] && tag[idx] == pc[31:IDX_BITS+2];

        assign pred_taken  = hit && (jump[idx] || ctr[idx][1]);
        assign pred_target = {target[idx], 2'b00};

        integer i;
        always @(posedge clk) begin
            if (rst) begin
                for (i = 0; i < N; i = i + 1) valid[i] <= 1'b0;
            end else if (upd_en) begin
                // allocate only on taken outcomes; keep counters on hits
                if (valid[uidx] && tag[uidx] == upd_pc[31:IDX_BITS+2]) begin
                    if (upd_taken) begin
                        if (ctr[uidx] != 2'b11) ctr[uidx] <= ctr[uidx] + 2'd1;
                        target[uidx] <= upd_target[31:2];
                    end else if (ctr[uidx] != 2'b00) begin
                        ctr[uidx] <= ctr[uidx] - 2'd1;
                    end
                    jump[uidx] <= upd_jump;
                end else if (upd_taken) begin
                    valid[uidx]  <= 1'b1;
                    tag[uidx]    <= upd_pc[31:IDX_BITS+2];
                    target[uidx] <= upd_target[31:2];
                    ctr[uidx]    <= 2'b10;     // weakly taken
                    jump[uidx]   <= upd_jump;
                end
            end
        end
    end else begin : g_nobp
        assign pred_taken  = 1'b0;
        assign pred_target = 32'd0;
    end endgenerate
endmodule
`default_nettype wire
