// =============================================================================
// kite_alu.v -- behavioural RV32I ALU (default). The gate-level twin is
// rtl/gates/gate_alu.v; select it with +define+KITE_GATE_ALU.
// =============================================================================
`timescale 1ns/1ps
`default_nettype none
`include "kite_defs.vh"

module kite_alu (
    input  wire [3:0]  op,
    input  wire [31:0] a,
    input  wire [31:0] b,
    output reg  [31:0] y
);
    always @* begin
        case (op)
            `ALU_ADD : y = a + b;
            `ALU_SUB : y = a - b;
            `ALU_SLL : y = a << b[4:0];
            `ALU_SLT : y = {31'd0, $signed(a) < $signed(b)};
            `ALU_SLTU: y = {31'd0, a < b};
            `ALU_XOR : y = a ^ b;
            `ALU_SRL : y = a >> b[4:0];
            `ALU_SRA : y = $unsigned($signed(a) >>> b[4:0]);
            `ALU_OR  : y = a | b;
            `ALU_AND : y = a & b;
            default  : y = 32'd0;
        endcase
    end
endmodule
`default_nettype wire
