// =============================================================================
// adders.v -- gate-level 32-bit adders built only from cells.v
// -----------------------------------------------------------------------------
//  * rca32   : ripple-carry adder, 32 x g_fa.            depth ~ 2N gates
//  * ks_adder32 : Kogge-Stone parallel-prefix adder.      depth ~ log2(N)+3
// Both are bit-exact; tests/unit/tb_adders.v checks them against '+' with
// exhaustive corner cases and 20k random vectors. The Kogge-Stone adder is
// the one used by the gate-level ALU (rtl/gates/gate_alu.v).
// =============================================================================
`timescale 1ns/1ps
`default_nettype none

module rca32 (
    input  wire [31:0] a,
    input  wire [31:0] b,
    input  wire        cin,
    output wire [31:0] sum,
    output wire        cout
);
    wire [32:0] c;
    assign c[0] = cin;
    genvar i;
    generate
        for (i = 0; i < 32; i = i + 1) begin : g_bit
            g_fa fa (.a(a[i]), .b(b[i]), .ci(c[i]), .s(sum[i]), .co(c[i+1]));
        end
    endgenerate
    assign cout = c[32];
endmodule

// -----------------------------------------------------------------------------
// Kogge-Stone: generate/propagate pre-processing, 5 prefix levels, post-process
//   g_i = a_i & b_i     p_i = a_i ^ b_i
//   (G,P)[i:j] o (G,P)[j-1:k] = (G_hi | P_hi & G_lo , P_hi & P_lo)
// The carry-in is folded in as bit position -1 (g_-1 = cin, p_-1 = 0), which
// keeps every prefix node identical.
// -----------------------------------------------------------------------------
module ks_adder32 (
    input  wire [31:0] a,
    input  wire [31:0] b,
    input  wire        cin,
    output wire [31:0] sum,
    output wire        cout
);
    // level arrays: index 0 = carry-in node, 1..32 = bits 0..31
    wire [32:0] G [0:5];
    wire [32:0] P [0:5];

    assign G[0][0] = cin;
    assign P[0][0] = 1'b0;

    genvar i, l;
    generate
        for (i = 0; i < 32; i = i + 1) begin : g_pre
            g_and2 u_g (.a(a[i]), .b(b[i]), .y(G[0][i+1]));
            g_xor2 u_p (.a(a[i]), .b(b[i]), .y(P[0][i+1]));
        end

        for (l = 0; l < 5; l = l + 1) begin : g_lvl
            for (i = 0; i <= 32; i = i + 1) begin : g_node
                if (i >= (1 << l)) begin : g_black
                    // black cell: G = Ghi | (Phi & Glo); P = Phi & Plo
                    wire pg;
                    g_and2 u_pg (.a(P[l][i]), .b(G[l][i-(1<<l)]), .y(pg));
                    g_or2  u_g  (.a(G[l][i]), .b(pg), .y(G[l+1][i]));
                    g_and2 u_p  (.a(P[l][i]), .b(P[l][i-(1<<l)]), .y(P[l+1][i]));
                end else begin : g_wire
                    assign G[l+1][i] = G[l][i];
                    assign P[l+1][i] = P[l][i];
                end
            end
        end

        // carry into bit i is G[5][i] (group generate of bits -1 .. i-1)
        for (i = 0; i < 32; i = i + 1) begin : g_sum
            g_xor2 u_s (.a(P[0][i+1]), .b(G[5][i]), .y(sum[i]));
        end
    endgenerate
    // node 32 spans bits 0..31 after 5 levels; fold in the carry-in node too
    wire cout_pg;
    g_and2 u_cpg (.a(P[5][32]), .b(G[5][0]), .y(cout_pg));
    g_or2  u_co  (.a(G[5][32]), .b(cout_pg), .y(cout));
endmodule

`default_nettype wire
