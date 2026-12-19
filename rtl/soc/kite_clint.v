// =============================================================================
// kite_clint.v -- core-local interruptor (SiFive-compatible register layout)
//   +0x0000 msip       bit0 -> machine software interrupt
//   +0x4000 mtimecmp   low  / +0x4004 high
//   +0xBFF8 mtime      low  / +0xBFFC high   (increments every DIV clocks)
// =============================================================================
`timescale 1ns/1ps
`default_nettype none

module kite_clint #(
    parameter DIV = 1
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        sel,
    input  wire        we,
    input  wire [15:0] addr,
    input  wire [31:0] wdata,
    input  wire [3:0]  be,
    output reg  [31:0] rdata,
    output reg         msip,
    output wire        mtip,
    output reg  [63:0] mtime
);
    reg [63:0] mtimecmp;
    reg [15:0] pre;

    assign mtip = (mtime >= mtimecmp);

    always @* begin
        case (addr)
            16'h0000: rdata = {31'd0, msip};
            16'h4000: rdata = mtimecmp[31:0];
            16'h4004: rdata = mtimecmp[63:32];
            16'hBFF8: rdata = mtime[31:0];
            16'hBFFC: rdata = mtime[63:32];
            default:  rdata = 32'd0;
        endcase
    end

    always @(posedge clk) begin
        if (rst) begin
            msip     <= 1'b0;
            mtime    <= 64'd0;
            mtimecmp <= 64'hFFFF_FFFF_FFFF_FFFF;
            pre      <= 16'd0;
        end else begin
            if (pre == DIV - 1) begin
                pre   <= 16'd0;
                mtime <= mtime + 64'd1;
            end else begin
                pre <= pre + 16'd1;
            end
            if (sel && we && be == 4'b1111) begin
                case (addr)
                    16'h0000: msip            <= wdata[0];
                    16'h4000: mtimecmp[31:0]  <= wdata;
                    16'h4004: mtimecmp[63:32] <= wdata;
                    16'hBFF8: mtime[31:0]     <= wdata;
                    16'hBFFC: mtime[63:32]    <= wdata;
                    default: ;
                endcase
            end
        end
    end
endmodule
`default_nettype wire
