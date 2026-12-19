// =============================================================================
// cells.v  --  Kite gate-level standard-cell library (behavioural primitives)
// -----------------------------------------------------------------------------
// Every arithmetic block in rtl/gates/ is built ONLY from these cells, which are
// in turn built ONLY from Verilog gate primitives (nand/nor/not/...). This is the
// "gate level" foundation of the gate-to-OS stack: the same CPU that boots KiteOS
// can be elaborated with its datapath made of these hand-instantiated gates
// (`define KITE_GATE_ALU), and yosys maps the remaining RTL onto an equivalent
// NAND/NOR/INV cell set (synth/kite_cells.lib).
//
// Cell        Function              Transistors (static CMOS, for area estimates)
// g_inv       Y = ~A                 2
// g_nand2     Y = ~(A & B)           4
// g_nor2      Y = ~(A | B)           4
// g_and2      Y = A & B              6
// g_or2       Y = A | B              6
// g_xor2      Y = A ^ B              8   (transmission-gate XOR)
// g_xnor2     Y = ~(A ^ B)           8
// g_aoi21     Y = ~((A & B) | C)     6
// g_oai21     Y = ~((A | B) & C)     6
// g_mux2      Y = S ? B : A          12
// g_fa        full adder            28   (mirror adder)
// =============================================================================
`timescale 1ns/1ps
`default_nettype none

module g_inv   (input wire a,          output wire y); not  (y, a);       endmodule
module g_nand2 (input wire a, b,       output wire y); nand (y, a, b);    endmodule
module g_nor2  (input wire a, b,       output wire y); nor  (y, a, b);    endmodule
module g_and2  (input wire a, b,       output wire y); and  (y, a, b);    endmodule
module g_or2   (input wire a, b,       output wire y); or   (y, a, b);    endmodule
module g_xor2  (input wire a, b,       output wire y); xor  (y, a, b);    endmodule
module g_xnor2 (input wire a, b,       output wire y); xnor (y, a, b);    endmodule

module g_aoi21 (input wire a, b, c, output wire y);
    wire ab;
    and (ab, a, b);
    nor (y, ab, c);
endmodule

module g_oai21 (input wire a, b, c, output wire y);
    wire ab;
    or   (ab, a, b);
    nand (y, ab, c);
endmodule

// 2:1 multiplexer built from four NAND2 + one INV (classic textbook mux)
module g_mux2 (input wire a, b, s, output wire y);
    wire sn, t0, t1;
    not  (sn, s);
    nand (t0, a, sn);
    nand (t1, b, s);
    nand (y, t0, t1);
endmodule

// Full adder from two half adders (XOR/AND) and an OR
module g_fa (input wire a, b, ci, output wire s, co);
    wire p, g, pc;
    xor (p, a, b);
    xor (s, p, ci);
    and (g, a, b);
    and (pc, p, ci);
    or  (co, g, pc);
endmodule

`default_nettype wire
