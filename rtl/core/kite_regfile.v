// =============================================================================
// kite_regfile.v -- 31 x 32-bit integer registers (x0 hard-wired to zero)
// Two asynchronous read ports with write-through bypass, one write port.
// =============================================================================
`timescale 1ns/1ps
`default_nettype none

module kite_regfile (
    input  wire        clk,
    input  wire [4:0]  ra1,
    input  wire [4:0]  ra2,
    output wire [31:0] rd1,
    output wire [31:0] rd2,
    input  wire        we,
    input  wire [4:0]  wa,
    input  wire [31:0] wd
);
    reg [31:0] r [1:31];
    integer i;
    initial for (i = 1; i < 32; i = i + 1) r[i] = 32'd0;

    always @(posedge clk)
        if (we && wa != 5'd0) r[wa] <= wd;

    // write-through: an instruction in ID sees the value being written by WB
    assign rd1 = (ra1 == 5'd0) ? 32'd0 : (we && wa == ra1) ? wd : r[ra1];
    assign rd2 = (ra2 == 5'd0) ? 32'd0 : (we && wa == ra2) ? wd : r[ra2];
endmodule
`default_nettype wire
