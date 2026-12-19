// =============================================================================
// kite_ram.v -- dual-port synchronous RAM (port A: instruction fetch, port B:
// data with byte enables). Infers block RAM on FPGAs. Contents are loaded from
// a $readmemh image: the +firmware=<file> plusarg wins over INIT_FILE.
// =============================================================================
`timescale 1ns/1ps
`default_nettype none

module kite_ram #(
    parameter WORDS     = 32768,          // 128 KiB
    parameter INIT_FILE = ""
) (
    input  wire        clk,
    // port A (read only)
    input  wire [31:0] a_addr,
    output reg  [31:0] a_rdata,
    // port B (read / write)
    input  wire        b_en,
    input  wire [31:0] b_addr,
    input  wire [3:0]  b_we,
    input  wire [31:0] b_wdata,
    output reg  [31:0] b_rdata
);
    localparam AW = $clog2(WORDS);
    reg [31:0] mem [0:WORDS-1];

`ifndef SYNTHESIS
    reg [1023:0] fw;
    integer i;
    initial begin
        for (i = 0; i < WORDS; i = i + 1) mem[i] = 32'h0000_0013; // NOP fill
        if ($value$plusargs("firmware=%s", fw)) $readmemh(fw, mem);
        else if (INIT_FILE != "") $readmemh(INIT_FILE, mem);
    end
`else
    initial if (INIT_FILE != "") $readmemh(INIT_FILE, mem);
`endif

    wire [AW-1:0] ai = a_addr[AW+1:2];
    wire [AW-1:0] bi = b_addr[AW+1:2];

    always @(posedge clk) a_rdata <= mem[ai];

    always @(posedge clk) begin
        if (b_en) begin
            if (b_we[0]) mem[bi][7:0]   <= b_wdata[7:0];
            if (b_we[1]) mem[bi][15:8]  <= b_wdata[15:8];
            if (b_we[2]) mem[bi][23:16] <= b_wdata[23:16];
            if (b_we[3]) mem[bi][31:24] <= b_wdata[31:24];
            b_rdata <= mem[bi];
        end
    end
endmodule
`default_nettype wire
