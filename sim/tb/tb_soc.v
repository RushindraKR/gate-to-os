// =============================================================================
// tb_soc.v -- Icarus Verilog testbench for the full Kite SoC
//   +firmware=<hex>     program image ($readmemh, loaded by kite_ram)
//   +trace=<file>       write the retirement trace (for tools/cosim.py)
//   +vcd=<file>         dump waveforms
//   +max_cycles=<n>     timeout (default 5,000,000)
//   +uart_in=<file>     bytes to type into the UART RX pin after boot
//   +quiet              do not echo UART output
// Exit: the program writes its exit code to SYSCON+0 (0 = pass).
// =============================================================================
`timescale 1ns/1ps

module tb_soc;
    localparam UART_DIV = 8;

    reg clk = 0, rst = 1;
    always #5 clk = ~clk;          // 100 MHz

    wire        uart_tx;
    reg         uart_rx = 1'b1;
    wire [7:0]  leds;
    wire        sim_exit;
    wire [31:0] sim_exit_code;
    wire        tv, trd_we, ttrap;
    wire [31:0] tpc, tinst, trd_val, tcause, ttpc;
    wire [4:0]  trd;

    kite_soc #(.UART_DIV(UART_DIV), .TIMER_DIV(1)) dut (
        .clk(clk), .rst(rst), .uart_tx(uart_tx), .uart_rx(uart_rx),
        .leds(leds), .switches(8'h5A),
        .sim_exit(sim_exit), .sim_exit_code(sim_exit_code),
        .trace_valid(tv), .trace_pc(tpc), .trace_inst(tinst), .trace_rd_we(trd_we),
        .trace_rd(trd), .trace_rd_val(trd_val), .trace_trap(ttrap),
        .trace_trap_cause(tcause), .trace_trap_pc(ttpc)
    );

    // ---------------- options ----------------
    reg [1023:0] fname;
    integer trace_fd = 0;
    integer max_cycles = 5000000;
    integer quiet = 0;
    integer cycles = 0;
    integer retired = 0;

    initial begin
        if ($value$plusargs("trace=%s", fname)) trace_fd = $fopen(fname, "w");
        if ($value$plusargs("vcd=%s", fname)) begin
            $dumpfile(fname);
            $dumpvars(0, tb_soc);
        end
        if ($value$plusargs("max_cycles=%d", max_cycles)) ;
        if ($test$plusargs("quiet")) quiet = 1;
        repeat (5) @(posedge clk);
        rst <= 0;
    end

    // ---------------- trace + cycle counting ----------------
    always @(posedge clk) if (!rst) begin
        cycles = cycles + 1;
        if (tv) retired = retired + 1;
        if (trace_fd != 0) begin
            // WB holds an older instruction than the one trapping in MEM
            if (tv)    $fwrite(trace_fd, "%08x %08x %2d %08x\n", tpc, tinst,
                               trd_we ? trd : 5'd0, trd_we ? trd_val : 32'd0);
            if (ttrap) $fwrite(trace_fd, "TRAP %08x %08x\n", tcause, ttpc);
        end
        if (sim_exit) begin
            $display("\n[tb] exit code %0d after %0d cycles, %0d instructions retired (CPI %0.3f)",
                     sim_exit_code, cycles, retired, retired ? cycles * 1.0 / retired : 0.0);
            if (trace_fd != 0) $fclose(trace_fd);
            if (sim_exit_code == 0) $display("[tb] PASS"); else $display("[tb] FAIL");
            $finish;
        end
        if (cycles >= max_cycles) begin
            $display("\n[tb] TIMEOUT after %0d cycles (pc in WB %08x)", cycles, tpc);
            if (trace_fd != 0) $fclose(trace_fd);
            $finish;
        end
    end

    // ---------------- UART receiver model (decodes the TX pin) ----------------
    integer i;
    reg [7:0] ch;
    initial begin
        forever begin
            @(negedge uart_tx);
            repeat (UART_DIV + UART_DIV / 2) @(posedge clk);
            for (i = 0; i < 8; i = i + 1) begin
                ch[i] = uart_tx;
                repeat (UART_DIV) @(posedge clk);
            end
            if (!quiet) $write("%c", ch);
            $fflush;
        end
    end

    // ---------------- UART transmitter model (drives the RX pin) ----------------
    integer in_fd, c, b;
    initial begin
        if ($value$plusargs("uart_in=%s", fname)) begin
            in_fd = $fopen(fname, "r");
            repeat (20000) @(posedge clk);
            c = $fgetc(in_fd);
            while (c != -1) begin
                uart_rx <= 1'b0; repeat (UART_DIV) @(posedge clk);
                for (b = 0; b < 8; b = b + 1) begin
                    uart_rx <= c[b]; repeat (UART_DIV) @(posedge clk);
                end
                uart_rx <= 1'b1; repeat (UART_DIV * 4) @(posedge clk);
                c = $fgetc(in_fd);
            end
        end
    end
endmodule
