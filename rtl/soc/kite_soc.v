// =============================================================================
// kite_soc.v -- Kite SoC: CPU + RAM + CLINT + UART + SYSCON on a simple bus
// -----------------------------------------------------------------------------
//   0x0200_0000 - 0x0200_FFFF   CLINT   (msip, mtimecmp, mtime)
//   0x1000_0000 - 0x1000_00FF   UART    (8N1, FIFOs, RX interrupt -> MEI)
//   0x1000_1000 - 0x1000_10FF   SYSCON  (+0 sim exit, +4 LEDs, +8 switches)
//   0x8000_0000 - 0x8001_FFFF   RAM     (128 KiB, dual-port, code + data)
// Any other address raises a load/store access fault in the core.
// =============================================================================
`timescale 1ns/1ps
`default_nettype none

module kite_soc #(
    parameter        RAM_WORDS  = 32768,
    parameter        RAM_INIT   = "",
    parameter        BP_ENABLE  = 1,
    parameter [15:0] UART_DIV   = 16'd868,
    parameter        TIMER_DIV  = 1
) (
    input  wire        clk,
    input  wire        rst,
    output wire        uart_tx,
    input  wire        uart_rx,
    output reg  [7:0]  leds,
    input  wire [7:0]  switches,
    // simulation control
    output reg         sim_exit,
    output reg  [31:0] sim_exit_code,
    // trace passthrough
    output wire        trace_valid,
    output wire [31:0] trace_pc,
    output wire [31:0] trace_inst,
    output wire        trace_rd_we,
    output wire [4:0]  trace_rd,
    output wire [31:0] trace_rd_val,
    output wire        trace_trap,
    output wire [31:0] trace_trap_cause,
    output wire [31:0] trace_trap_pc
);
    localparam [31:0] RAM_BASE = 32'h8000_0000;
    localparam [31:0] RAM_SIZE = RAM_WORDS * 4;

    wire [31:0] imem_addr, imem_rdata;
    wire [31:0] d_addr, d_wdata, d_rdata;
    wire [3:0]  d_be;
    wire        d_we, d_re;
    wire        msip, mtip, uart_irq;
    wire [63:0] mtime;

    // ---------------- address decode ----------------
    wire sel_ram   = (d_addr - RAM_BASE) < RAM_SIZE;
    wire sel_clint = d_addr[31:16] == 16'h0200;
    wire sel_uart  = d_addr[31:8]  == 24'h10_0000;
    wire sel_sys   = d_addr[31:8]  == 24'h10_0010;
    wire d_fault   = !(sel_ram || sel_clint || sel_uart || sel_sys);

`ifdef KITE_GATE_NETLIST
    // post-synthesis gate-level netlist of the core (synth/out/kite_core_netlist.v),
    // synthesized with the default parameters (reset 0x80000000, 128 KiB, BTB on)
    kite_core u_cpu (
`else
    kite_core #(
        .RESET_PC(RAM_BASE), .IMEM_BASE(RAM_BASE), .IMEM_SIZE(RAM_SIZE),
        .BP_ENABLE(BP_ENABLE)
    ) u_cpu (
`endif
        .clk(clk), .rst(rst),
        .imem_addr(imem_addr), .imem_rdata(imem_rdata),
        .dmem_addr(d_addr), .dmem_wdata(d_wdata), .dmem_be(d_be),
        .dmem_we(d_we), .dmem_re(d_re), .dmem_rdata(d_rdata), .dmem_fault(d_fault),
        .irq_soft(msip), .irq_timer(mtip), .irq_ext(uart_irq), .mtime(mtime),
        .trace_valid(trace_valid), .trace_pc(trace_pc), .trace_inst(trace_inst),
        .trace_rd_we(trace_rd_we), .trace_rd(trace_rd), .trace_rd_val(trace_rd_val),
        .trace_trap(trace_trap), .trace_trap_cause(trace_trap_cause), .trace_trap_pc(trace_trap_pc)
    );

    // ---------------- RAM ----------------
    wire [31:0] ram_rdata;
    kite_ram #(.WORDS(RAM_WORDS), .INIT_FILE(RAM_INIT)) u_ram (
        .clk(clk),
        .a_addr(imem_addr), .a_rdata(imem_rdata),
        .b_en((d_we || d_re) && sel_ram), .b_addr(d_addr),
        .b_we(d_we ? d_be : 4'b0000), .b_wdata(d_wdata), .b_rdata(ram_rdata)
    );

    // ---------------- CLINT ----------------
    wire [31:0] clint_rdata;
    kite_clint #(.DIV(TIMER_DIV)) u_clint (
        .clk(clk), .rst(rst), .sel(sel_clint), .we(d_we), .addr(d_addr[15:0]),
        .wdata(d_wdata), .be(d_be), .rdata(clint_rdata),
        .msip(msip), .mtip(mtip), .mtime(mtime)
    );

    // ---------------- UART ----------------
    wire [31:0] uart_rdata;
    kite_uart #(.DEFAULT_DIV(UART_DIV)) u_uart (
        .clk(clk), .rst(rst), .sel(sel_uart), .we(d_we), .re(d_re),
        .addr(d_addr[4:0]), .wdata(d_wdata), .rdata(uart_rdata),
        .irq(uart_irq), .tx(uart_tx), .rx(uart_rx)
    );

    // ---------------- SYSCON ----------------
    reg [31:0] sys_rdata;
    always @* begin
        case (d_addr[7:0])
            8'h04:   sys_rdata = {24'd0, leds};
            8'h08:   sys_rdata = {24'd0, switches};
            8'h0C:   sys_rdata = RAM_SIZE;
            default: sys_rdata = 32'd0;
        endcase
    end
    always @(posedge clk) begin
        if (rst) begin
            leds <= 8'd0; sim_exit <= 1'b0; sim_exit_code <= 32'd0;
        end else if (d_we && sel_sys) begin
            if (d_addr[7:0] == 8'h00) begin sim_exit <= 1'b1; sim_exit_code <= d_wdata; end
            if (d_addr[7:0] == 8'h04) leds <= d_wdata[7:0];
        end
    end

    // ---------------- read-data return (1-cycle latency) ----------------
    reg [1:0]  rsel;
    reg [31:0] io_rdata;
    always @(posedge clk) begin
        rsel     <= sel_ram ? 2'd0 : sel_clint ? 2'd1 : sel_uart ? 2'd2 : 2'd3;
        io_rdata <= sel_clint ? clint_rdata : sel_uart ? uart_rdata : sys_rdata;
    end
    assign d_rdata = (rsel == 2'd0) ? ram_rdata : io_rdata;
endmodule
`default_nettype wire
