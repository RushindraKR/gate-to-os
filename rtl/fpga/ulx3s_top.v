// =============================================================================
// ulx3s_top.v -- Kite SoC on a ULX3S board (Lattice ECP5 LFE5U-85F)
//   25 MHz oscillator -> EHXPLLL -> 20 MHz CPU clock (place & route Fmax of
//   the SoC is ~24 MHz, so 20 MHz leaves margin), FTDI UART at 115200 8N1,
//   8 LEDs, 4 DIP switches, button 1 = reset. KiteOS is baked into block RAM.
// =============================================================================
`default_nettype none
module ulx3s_top (
    input  wire       clk_25mhz,
    input  wire [6:0] btn,        // btn[0] is active-low PWR, btn[1..6] active-high
    input  wire [3:0] sw,
    output wire [7:0] led,
    output wire       ftdi_rxd,   // FPGA -> PC
    input  wire       ftdi_txd    // PC -> FPGA
);
    // PLL: 25 MHz / 5 * 4 = 20 MHz (VCO = 20 MHz * 30 = 600 MHz)
    wire clk, pll_locked;
    (* FREQUENCY_PIN_CLKI="25", FREQUENCY_PIN_CLKOP="20", ICP_CURRENT="12",
       LPF_RESISTOR="8", MFG_ENABLE_FILTEROPAMP="1", MFG_GMCREF_SEL="2" *)
    EHXPLLL #(
        .PLLRST_ENA("DISABLED"), .INTFB_WAKE("DISABLED"), .STDBY_ENABLE("DISABLED"),
        .DPHASE_SOURCE("DISABLED"), .OUTDIVIDER_MUXA("DIVA"), .OUTDIVIDER_MUXB("DIVB"),
        .OUTDIVIDER_MUXC("DIVC"), .OUTDIVIDER_MUXD("DIVD"),
        .CLKI_DIV(5), .CLKOP_ENABLE("ENABLED"), .CLKOP_DIV(30), .CLKOP_CPHASE(15),
        .CLKOP_FPHASE(0), .FEEDBK_PATH("CLKOP"), .CLKFB_DIV(4)
    ) u_pll (
        .RST(1'b0), .STDBY(1'b0), .CLKI(clk_25mhz), .CLKOP(clk), .CLKFB(clk),
        .CLKINTFB(), .PHASESEL0(1'b0), .PHASESEL1(1'b0), .PHASEDIR(1'b1),
        .PHASESTEP(1'b1), .PHASELOADREG(1'b1), .PLLWAKESYNC(1'b0), .ENCLKOP(1'b0),
        .LOCK(pll_locked)
    );

    // reset synchroniser: hold reset for 16 cycles after PLL lock or btn[1]
    reg [4:0] rst_cnt = 5'd0;
    wire rst = !rst_cnt[4];
    always @(posedge clk)
        if (btn[1] || !pll_locked) rst_cnt <= 5'd0;
        else if (rst) rst_cnt <= rst_cnt + 5'd1;

    kite_soc #(
        .RAM_INIT("../build/sw/kiteos.hex"),
        .UART_DIV(16'd174),                 // 20 MHz / 115200
        .TIMER_DIV(1)
    ) soc (
        .clk(clk), .rst(rst),
        .uart_tx(ftdi_rxd), .uart_rx(ftdi_txd),
        .leds(led), .switches({4'd0, sw}),
        .sim_exit(), .sim_exit_code(),
        .trace_valid(), .trace_pc(), .trace_inst(), .trace_rd_we(), .trace_rd(),
        .trace_rd_val(), .trace_trap(), .trace_trap_cause(), .trace_trap_pc()
    );
endmodule
`default_nettype wire
