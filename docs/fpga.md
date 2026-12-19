# FPGA build (ULX3S, Lattice ECP5 LFE5U-85F)

```bash
make sw       # KiteOS image is baked into the block RAM
make synth    # includes synth_ecp5 of rtl/fpga/ulx3s_top.v
make pnr      # nextpnr-ecp5 + ecppack (or yowasp-ecppack)
# program: openFPGALoader -b ulx3s synth/out/kite_ulx3s.bit
# terminal: screen /dev/ttyUSB0 115200
```

* Clock: 25 MHz oscillator -> EHXPLLL -> 20 MHz.
* UART: FTDI, 115,200 8N1 (`UART_DIV = 174`).
* Button 1 resets, LEDs and DIP switches are mapped to SYSCON.

| Resource | Used |
|---|---|
| LUT4 (TRELLIS_COMB) | 8,673 / 83,640 (10%) |
| FF | 1,841 (2%) |
| DP16KD | 131 / 208 (62%) |
| MULT18X18D | 4 |
| EHXPLLL | 1 |
| Fmax | 24.7 MHz (20 MHz constraint met) |

The design has been placed, routed and packed to a bitstream; it has not been run on a
physical board yet. Critical path: data BRAM -> load align -> WB forward -> branch compare ->
next-PC mux -> instruction BRAM address.

An iCE40 mapping of the core alone is in `synth/out/ice40_core_stat.txt` (5,202 LUT4);
the 128 KiB RAM does not fit iCE40 block RAM.
