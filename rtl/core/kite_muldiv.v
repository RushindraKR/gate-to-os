// =============================================================================
// kite_muldiv.v -- RV32M unit
//   MUL/MULH/MULHSU/MULHU : single-cycle 33x33 signed multiplier (maps to DSPs)
//   DIV/DIVU/REM/REMU     : iterative restoring divider, 1 bit / cycle
//                           (33 cycles; EX stage stalls while busy)
// Divide-by-zero and signed overflow follow the RISC-V spec (no traps).
// =============================================================================
`timescale 1ns/1ps
`default_nettype none

module kite_muldiv (
    input  wire        clk,
    input  wire        rst,
    input  wire        valid,     // EX holds a valid M instruction
    input  wire        kill,      // pipeline flush: abort any division
    input  wire [2:0]  funct3,
    input  wire [31:0] a,
    input  wire [31:0] b,
    output reg  [31:0] result,
    output wire        stall      // hold EX (division in progress)
);
    wire is_div = funct3[2];

    // ---------------- multiplier ----------------
    wire a_signed = (funct3[1:0] == 2'b01) || (funct3[1:0] == 2'b10); // MULH, MULHSU
    wire b_signed = (funct3[1:0] == 2'b01);                           // MULH
    wire signed [32:0] ma = {a_signed & a[31], a};
    wire signed [32:0] mb = {b_signed & b[31], b};
    wire signed [65:0] prod = ma * mb;

    // ---------------- divider ----------------
    reg        busy, done;
    reg [5:0]  count;
    reg [31:0] quo, rem, dvsr;
    reg        neg_q, neg_r, by_zero;
    reg [31:0] a_save;
    reg [31:0] q_res, r_res;

    wire        sgn   = ~funct3[0];                 // DIV, REM are signed
    wire [31:0] a_abs = (sgn && a[31]) ? -a : a;
    wire [31:0] b_abs = (sgn && b[31]) ? -b : b;

    wire [32:0] trial = {rem, quo[31]} - {1'b0, dvsr};

    always @(posedge clk) begin
        if (rst || kill) begin
            busy <= 1'b0;
            done <= 1'b0;
        end else if (done) begin
            done <= 1'b0;                            // result consumed this cycle
        end else if (busy) begin
            if (!trial[32]) begin
                rem <= trial[31:0];
                quo <= {quo[30:0], 1'b1};
            end else begin
                rem <= {rem[30:0], quo[31]};
                quo <= {quo[30:0], 1'b0};
            end
            count <= count - 6'd1;
            if (count == 6'd1) begin
                busy <= 1'b0;
                done <= 1'b1;
            end
        end else if (valid && is_div) begin
            busy    <= 1'b1;
            count   <= 6'd32;
            quo     <= a_abs;
            rem     <= 32'd0;
            dvsr    <= b_abs;
            neg_q   <= sgn && (a[31] ^ b[31]);
            neg_r   <= sgn && a[31];
            by_zero <= (b == 32'd0);
            a_save  <= a;
        end
    end

    always @* begin
        q_res = neg_q ? -quo : quo;
        r_res = neg_r ? -rem : rem;
        if (by_zero) begin
            q_res = 32'hFFFF_FFFF;
            r_res = a_save;
        end
    end

    always @* begin
        case (funct3)
            3'b000: result = prod[31:0];     // MUL
            3'b001,
            3'b010,
            3'b011: result = prod[63:32];    // MULH, MULHSU, MULHU
            3'b100,
            3'b101: result = q_res;          // DIV, DIVU
            default: result = r_res;         // REM, REMU
        endcase
    end

    assign stall = valid && is_div && !done;
endmodule
`default_nettype wire
