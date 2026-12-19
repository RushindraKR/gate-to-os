// tb_gate_alu.v -- equivalence test: gate-level adders + ALU vs. behavioural ALU
//   * rca32 and ks_adder32 vs '+' (corner cases + random)
//   * gate_alu vs kite_alu for all 10 operations (corner cases + random)
`timescale 1ns/1ps
`include "kite_defs.vh"
module tb_gate_alu;
    reg  [31:0] a, b; reg cin; reg [3:0] op;
    wire [31:0] s_rca, s_ks, y_gate, y_ref; wire c_rca, c_ks;
    rca32      u_rca (.a(a), .b(b), .cin(cin), .sum(s_rca), .cout(c_rca));
    ks_adder32 u_ks  (.a(a), .b(b), .cin(cin), .sum(s_ks),  .cout(c_ks));
    gate_alu   u_g   (.op(op), .a(a), .b(b), .y(y_gate));
    kite_alu   u_r   (.op(op), .a(a), .b(b), .y(y_ref));

    integer i, j, k, errors = 0, checks = 0;
    reg [31:0] corner [0:11];
    task check;
        reg [32:0] exp;
        begin
            #1;
            exp = {1'b0, a} + {1'b0, b} + cin;
            checks = checks + 1;
            if ({c_rca, s_rca} !== exp) begin errors = errors + 1;
                if (errors < 10) $display("RCA  mismatch a=%h b=%h cin=%b got %h exp %h", a, b, cin, {c_rca,s_rca}, exp); end
            if ({c_ks, s_ks} !== exp) begin errors = errors + 1;
                if (errors < 10) $display("KS   mismatch a=%h b=%h cin=%b got %h exp %h", a, b, cin, {c_ks,s_ks}, exp); end
            if (op <= 4'd9 && y_gate !== y_ref) begin errors = errors + 1;
                if (errors < 10) $display("ALU  mismatch op=%0d a=%h b=%h got %h exp %h", op, a, b, y_gate, y_ref); end
        end
    endtask

    initial begin
        corner[0]=0; corner[1]=1; corner[2]=32'hFFFF_FFFF; corner[3]=32'h8000_0000;
        corner[4]=32'h7FFF_FFFF; corner[5]=32'h0000_001F; corner[6]=32'h0000_0020;
        corner[7]=32'hAAAA_AAAA; corner[8]=32'h5555_5555; corner[9]=32'h8000_0001;
        corner[10]=32'hFFFF_FFFE; corner[11]=32'h0000_FFFF;
        for (op = 0; op < 10; op = op + 1)
            for (i = 0; i < 12; i = i + 1)
                for (j = 0; j < 12; j = j + 1)
                    for (k = 0; k < 2; k = k + 1) begin
                        a = corner[i]; b = corner[j]; cin = k; check;
                    end
        for (i = 0; i < 20000; i = i + 1) begin
            a = $random; b = $random; cin = $random; op = $unsigned($random) % 10;
            if (i % 4 == 1) b = a;                 // equal operands (slt/sltu edge)
            if (i % 4 == 2) b = ~a;                // full carry-propagate chain
            check;
        end
        $display("gate-level equivalence: %0d vectors, %0d errors -> %s", checks, errors, errors ? "FAIL" : "PASS");
        $finish;
    end
endmodule
