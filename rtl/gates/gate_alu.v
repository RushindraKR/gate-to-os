// =============================================================================
// gate_alu.v -- RV32I ALU whose datapath is built only from cells.v gates
// -----------------------------------------------------------------------------
//  * add/sub/slt/sltu : one Kogge-Stone adder, B inverted through XOR gates
//  * shifts           : 5-level logarithmic barrel shifter of g_mux2 cells;
//                       left shifts reuse the right shifter by bit reversal
//  * and/or/xor       : 32-wide gate arrays
//  * result select    : AND-OR one-hot selection tree
// Only the 4-bit opcode -> one-hot select decode is written behaviourally
// (it is 10 small product terms). Pin-compatible with rtl/core/kite_alu.v and
// selected with `define KITE_GATE_ALU.
// =============================================================================
`timescale 1ns/1ps
`default_nettype none
`include "kite_defs.vh"

module barrel_shr32 (
    input  wire [31:0] d,
    input  wire [4:0]  sh,
    input  wire        fill,    // 0 = logical, msb = arithmetic
    output wire [31:0] q
);
    wire [31:0] s [0:5];
    assign s[0] = d;
    genvar l, i;
    generate
        for (l = 0; l < 5; l = l + 1) begin : g_lvl
            for (i = 0; i < 32; i = i + 1) begin : g_bit
                wire hi = (i + (1 << l) < 32) ? s[l][(i + (1 << l)) % 32] : fill;
                g_mux2 m (.a(s[l][i]), .b(hi), .s(sh[l]), .y(s[l+1][i]));
            end
        end
    endgenerate
    assign q = s[5];
endmodule

module gate_alu (
    input  wire [3:0]  op,
    input  wire [31:0] a,
    input  wire [31:0] b,
    output wire [31:0] y
);
    // ---------------- control decode (behavioural, tiny) ----------------
    wire is_sub  = (op == `ALU_SUB) | (op == `ALU_SLT) | (op == `ALU_SLTU);
    wire sel_add = (op == `ALU_ADD) | (op == `ALU_SUB);
    wire sel_slt = (op == `ALU_SLT);
    wire sel_sltu= (op == `ALU_SLTU);
    wire sel_xor = (op == `ALU_XOR);
    wire sel_or  = (op == `ALU_OR);
    wire sel_and = (op == `ALU_AND);
    wire sel_shr = (op == `ALU_SRL) | (op == `ALU_SRA);
    wire sel_shl = (op == `ALU_SLL);
    wire arith   = (op == `ALU_SRA);

    genvar i;
    // ---------------- adder / subtractor ----------------
    wire [31:0] b_x, sum;
    wire cout;
    generate for (i = 0; i < 32; i = i + 1) begin : g_binv
        g_xor2 x (.a(b[i]), .b(is_sub), .y(b_x[i]));
    end endgenerate
    ks_adder32 u_add (.a(a), .b(b_x), .cin(is_sub), .sum(sum), .cout(cout));

    // signed less-than = N xor V ; unsigned less-than = ~carry
    wire v_t0, v_t1, ovf, lt_s, lt_u;
    g_xnor2 u_v0 (.a(a[31]), .b(b_x[31]), .y(v_t0));   // operands same sign
    g_xor2  u_v1 (.a(a[31]), .b(sum[31]), .y(v_t1));   // result flipped
    g_and2  u_v2 (.a(v_t0), .b(v_t1), .y(ovf));
    g_xor2  u_lt (.a(sum[31]), .b(ovf), .y(lt_s));
    g_inv   u_lu (.a(cout), .y(lt_u));

    // ---------------- shifter ----------------
    wire [31:0] a_rev, shr_in, shr_out, shl_out;
    wire fill;
    g_and2 u_fill (.a(arith), .b(a[31]), .y(fill));
    generate for (i = 0; i < 32; i = i + 1) begin : g_rev
        assign a_rev[i] = a[31-i];
        g_mux2 m (.a(a[i]), .b(a_rev[i]), .s(sel_shl), .y(shr_in[i]));
        assign shl_out[i] = shr_out[31-i];
    end endgenerate
    barrel_shr32 u_shr (.d(shr_in), .sh(b[4:0]), .fill(fill), .q(shr_out));

    // ---------------- logic + one-hot result select ----------------
    generate for (i = 0; i < 32; i = i + 1) begin : g_out
        wire t_and, t_or, t_xor;
        wire s_add, s_and, s_or, s_xor, s_shr, s_shl, s_cmp;
        wire o0, o1, o2, o3, o4;
        g_and2 l_and (.a(a[i]), .b(b[i]), .y(t_and));
        g_or2  l_or  (.a(a[i]), .b(b[i]), .y(t_or));
        g_xor2 l_xor (.a(a[i]), .b(b[i]), .y(t_xor));
        g_and2 k0 (.a(sum[i]),     .b(sel_add), .y(s_add));
        g_and2 k1 (.a(t_and),      .b(sel_and), .y(s_and));
        g_and2 k2 (.a(t_or),       .b(sel_or),  .y(s_or));
        g_and2 k3 (.a(t_xor),      .b(sel_xor), .y(s_xor));
        g_and2 k4 (.a(shr_out[i]), .b(sel_shr), .y(s_shr));
        g_and2 k5 (.a(shl_out[i]), .b(sel_shl), .y(s_shl));
        if (i == 0) begin : g_cmp
            wire c_s, c_u;
            g_and2 k6 (.a(lt_s), .b(sel_slt),  .y(c_s));
            g_and2 k7 (.a(lt_u), .b(sel_sltu), .y(c_u));
            g_or2  k8 (.a(c_s), .b(c_u), .y(s_cmp));
        end else begin : g_nocmp
            assign s_cmp = 1'b0;
        end
        g_or2 r0 (.a(s_add), .b(s_and), .y(o0));
        g_or2 r1 (.a(s_or),  .b(s_xor), .y(o1));
        g_or2 r2 (.a(s_shr), .b(s_shl), .y(o2));
        g_or2 r3 (.a(o0), .b(o1), .y(o3));
        g_or2 r4 (.a(o2), .b(s_cmp), .y(o4));
        g_or2 r5 (.a(o3), .b(o4), .y(y[i]));
    end endgenerate
endmodule

`default_nettype wire
