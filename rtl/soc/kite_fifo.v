// kite_fifo.v -- small synchronous FIFO (power-of-two depth, show-ahead)
`timescale 1ns/1ps
`default_nettype none
module kite_fifo #(parameter W = 8, parameter DEPTH_LOG2 = 4) (
    input  wire         clk,
    input  wire         rst,
    input  wire         push,
    input  wire [W-1:0] din,
    input  wire         pop,
    output wire [W-1:0] dout,
    output wire         empty,
    output wire         full,
    output wire [DEPTH_LOG2:0] count
);
    reg [W-1:0] mem [0:(1<<DEPTH_LOG2)-1];
    reg [DEPTH_LOG2:0] wp, rp;
    assign count = wp - rp;
    assign empty = (wp == rp);
    assign full  = (count == (1 << DEPTH_LOG2));
    assign dout  = mem[rp[DEPTH_LOG2-1:0]];
    always @(posedge clk) begin
        if (rst) begin
            wp <= 0; rp <= 0;
        end else begin
            if (push && !full) begin
                mem[wp[DEPTH_LOG2-1:0]] <= din;
                wp <= wp + 1'b1;
            end
            if (pop && !empty) rp <= rp + 1'b1;
        end
    end
endmodule
`default_nettype wire
