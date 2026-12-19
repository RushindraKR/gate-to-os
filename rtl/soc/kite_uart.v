// =============================================================================
// kite_uart.v -- 8N1 UART with 16-byte TX and RX FIFOs and an RX interrupt
//   +0x00 TXDATA  W  push byte into TX FIFO (dropped if full)
//   +0x04 RXDATA  R  [31] = FIFO was empty, [7:0] = byte (read pops)
//   +0x08 STATUS  R  [0] tx_full [1] rx_avail [2] tx_idle (FIFO empty & shifter idle)
//   +0x0C CTRL    RW [0] rx interrupt enable
//   +0x10 DIV     RW clocks per bit (baud = f_clk / DIV)
// =============================================================================
`timescale 1ns/1ps
`default_nettype none

module kite_uart #(
    parameter [15:0] DEFAULT_DIV = 16'd868     // 100 MHz / 115200
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        sel,
    input  wire        we,
    input  wire        re,
    input  wire [4:0]  addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    output wire        irq,
    output reg         tx,
    input  wire        rx
);
    reg [15:0] div;
    reg        rx_ie;

    // ---------------- TX ----------------
    wire       txf_empty, txf_full;
    wire [7:0] txf_dout;
    reg        tx_busy;
    reg [3:0]  tx_bit;
    reg [15:0] tx_cnt;
    reg [9:0]  tx_shift;
    wire       tx_pop = !tx_busy && !txf_empty;

    kite_fifo #(.W(8), .DEPTH_LOG2(4)) u_txf (
        .clk(clk), .rst(rst), .push(sel && we && addr == 5'h00), .din(wdata[7:0]),
        .pop(tx_pop), .dout(txf_dout), .empty(txf_empty), .full(txf_full), .count()
    );

    always @(posedge clk) begin
        if (rst) begin
            tx <= 1'b1; tx_busy <= 1'b0; tx_cnt <= 0; tx_bit <= 0;
        end else if (tx_pop) begin
            tx_busy  <= 1'b1;
            tx_shift <= {1'b1, txf_dout, 1'b0};   // stop, data, start
            tx_bit   <= 4'd0;
            tx_cnt   <= 16'd0;
        end else if (tx_busy) begin
            tx <= tx_shift[0];
            if (tx_cnt == div - 16'd1) begin
                tx_cnt   <= 16'd0;
                tx_shift <= {1'b1, tx_shift[9:1]};
                tx_bit   <= tx_bit + 4'd1;
                if (tx_bit == 4'd9) begin tx_busy <= 1'b0; tx <= 1'b1; end
            end else begin
                tx_cnt <= tx_cnt + 16'd1;
            end
        end
    end

    // ---------------- RX ----------------
    reg  [2:0] rx_sync;
    wire       rx_s = rx_sync[2];
    reg        rx_busy;
    reg [15:0] rx_cnt;
    reg [3:0]  rx_bit;
    reg [7:0]  rx_shift;
    reg        rx_push;
    wire       rxf_empty, rxf_full;
    wire [7:0] rxf_dout;
    wire       rx_pop = sel && re && addr == 5'h04;

    kite_fifo #(.W(8), .DEPTH_LOG2(4)) u_rxf (
        .clk(clk), .rst(rst), .push(rx_push), .din(rx_shift),
        .pop(rx_pop), .dout(rxf_dout), .empty(rxf_empty), .full(rxf_full), .count()
    );

    always @(posedge clk) begin
        rx_sync <= {rx_sync[1:0], rx};
        rx_push <= 1'b0;
        if (rst) begin
            rx_busy <= 1'b0; rx_sync <= 3'b111;
        end else if (!rx_busy) begin
            if (!rx_s) begin                      // start bit edge
                rx_busy <= 1'b1;
                rx_cnt  <= {1'b0, div[15:1]};     // sample mid-bit
                rx_bit  <= 4'd0;
            end
        end else begin
            if (rx_cnt == 16'd0) begin
                rx_cnt <= div - 16'd1;
                rx_bit <= rx_bit + 4'd1;
                if (rx_bit == 4'd0) begin
                    if (rx_s) rx_busy <= 1'b0;    // false start
                end else if (rx_bit <= 4'd8) begin
                    rx_shift <= {rx_s, rx_shift[7:1]};
                end else begin
                    rx_busy <= 1'b0;              // stop bit
                    rx_push <= rx_s;              // framing error -> drop
                end
            end else begin
                rx_cnt <= rx_cnt - 16'd1;
            end
        end
    end

    // ---------------- registers ----------------
    always @(posedge clk) begin
        if (rst) begin
            div   <= DEFAULT_DIV;
            rx_ie <= 1'b0;
        end else if (sel && we) begin
            if (addr == 5'h0C) rx_ie <= wdata[0];
            if (addr == 5'h10) div   <= wdata[15:0];
        end
    end

    always @* begin
        case (addr)
            5'h04:   rdata = {rxf_empty, 23'd0, rxf_empty ? 8'd0 : rxf_dout};
            5'h08:   rdata = {29'd0, txf_empty && !tx_busy, !rxf_empty, txf_full};
            5'h0C:   rdata = {31'd0, rx_ie};
            5'h10:   rdata = {16'd0, div};
            default: rdata = 32'd0;
        endcase
    end

    assign irq = rx_ie && !rxf_empty;
endmodule
`default_nettype wire
