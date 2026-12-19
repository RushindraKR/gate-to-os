// =============================================================================
// kite_decode.v -- RV32IM + Zicsr instruction decoder (purely combinational)
// =============================================================================
`timescale 1ns/1ps
`default_nettype none
`include "kite_defs.vh"

module kite_decode (
    input  wire [31:0] inst,
    output wire [4:0]  rs1,
    output wire [4:0]  rs2,
    output wire [4:0]  rd,
    output reg  [31:0] imm,
    output reg         use_rs1,
    output reg         use_rs2,
    output reg         reg_write,
    output reg  [3:0]  alu_op,
    output reg  [1:0]  alu_a_sel,   // 0 = rs1, 1 = pc, 2 = zero
    output reg         alu_b_imm,   // 1 = immediate, 0 = rs2
    output reg  [1:0]  wb_sel,
    output reg         is_branch,
    output reg         is_jal,
    output reg         is_jalr,
    output reg         is_load,
    output reg         is_store,
    output reg         is_md,
    output reg         is_csr,
    output reg         is_ecall,
    output reg         is_ebreak,
    output reg         is_mret,
    output reg         is_fencei,
    output reg         illegal
);
    wire [6:0] opcode = inst[6:0];
    wire [2:0] funct3 = inst[14:12];
    wire [6:0] funct7 = inst[31:25];

    assign rs1 = inst[19:15];
    assign rs2 = inst[24:20];
    assign rd  = inst[11:7];

    wire [31:0] imm_i = {{20{inst[31]}}, inst[31:20]};
    wire [31:0] imm_s = {{20{inst[31]}}, inst[31:25], inst[11:7]};
    wire [31:0] imm_b = {{19{inst[31]}}, inst[31], inst[7], inst[30:25], inst[11:8], 1'b0};
    wire [31:0] imm_u = {inst[31:12], 12'd0};
    wire [31:0] imm_j = {{11{inst[31]}}, inst[31], inst[19:12], inst[20], inst[30:21], 1'b0};

    always @* begin
        imm       = imm_i;
        use_rs1   = 1'b0;
        use_rs2   = 1'b0;
        reg_write = 1'b0;
        alu_op    = `ALU_ADD;
        alu_a_sel = 2'd0;
        alu_b_imm = 1'b1;
        wb_sel    = `WB_ALU;
        is_branch = 1'b0;
        is_jal    = 1'b0;
        is_jalr   = 1'b0;
        is_load   = 1'b0;
        is_store  = 1'b0;
        is_md     = 1'b0;
        is_csr    = 1'b0;
        is_ecall  = 1'b0;
        is_ebreak = 1'b0;
        is_mret   = 1'b0;
        is_fencei = 1'b0;
        illegal   = 1'b0;

        if (inst[1:0] != 2'b11) begin
            illegal = 1'b1;                       // no compressed extension
        end else case (opcode)
            `OP_LUI: begin
                imm = imm_u; reg_write = 1'b1; alu_a_sel = 2'd2;
            end
            `OP_AUIPC: begin
                imm = imm_u; reg_write = 1'b1; alu_a_sel = 2'd1;
            end
            `OP_JAL: begin
                imm = imm_j; reg_write = 1'b1; is_jal = 1'b1; wb_sel = `WB_PC4;
            end
            `OP_JALR: begin
                imm = imm_i; reg_write = 1'b1; is_jalr = 1'b1; use_rs1 = 1'b1;
                wb_sel = `WB_PC4;
                if (funct3 != 3'b000) illegal = 1'b1;
            end
            `OP_BRANCH: begin
                imm = imm_b; is_branch = 1'b1; use_rs1 = 1'b1; use_rs2 = 1'b1;
                if (funct3 == 3'b010 || funct3 == 3'b011) illegal = 1'b1;
            end
            `OP_LOAD: begin
                imm = imm_i; is_load = 1'b1; use_rs1 = 1'b1; reg_write = 1'b1;
                if (funct3 == 3'b011 || funct3 == 3'b110 || funct3 == 3'b111) illegal = 1'b1;
            end
            `OP_STORE: begin
                imm = imm_s; is_store = 1'b1; use_rs1 = 1'b1; use_rs2 = 1'b1;
                if (funct3 > 3'b010) illegal = 1'b1;
            end
            `OP_IMM: begin
                imm = imm_i; use_rs1 = 1'b1; reg_write = 1'b1;
                case (funct3)
                    3'b000: alu_op = `ALU_ADD;
                    3'b010: alu_op = `ALU_SLT;
                    3'b011: alu_op = `ALU_SLTU;
                    3'b100: alu_op = `ALU_XOR;
                    3'b110: alu_op = `ALU_OR;
                    3'b111: alu_op = `ALU_AND;
                    3'b001: begin
                        alu_op = `ALU_SLL;
                        if (funct7 != 7'b0000000) illegal = 1'b1;
                    end
                    default: begin // 3'b101
                        alu_op = funct7[5] ? `ALU_SRA : `ALU_SRL;
                        if (funct7 != 7'b0000000 && funct7 != 7'b0100000) illegal = 1'b1;
                    end
                endcase
            end
            `OP_REG: begin
                use_rs1 = 1'b1; use_rs2 = 1'b1; reg_write = 1'b1; alu_b_imm = 1'b0;
                if (funct7 == 7'b0000001) begin
                    is_md  = 1'b1;
                    wb_sel = `WB_MD;
                end else if (funct7 == 7'b0000000 || funct7 == 7'b0100000) begin
                    case (funct3)
                        3'b000: alu_op = funct7[5] ? `ALU_SUB : `ALU_ADD;
                        3'b001: alu_op = `ALU_SLL;
                        3'b010: alu_op = `ALU_SLT;
                        3'b011: alu_op = `ALU_SLTU;
                        3'b100: alu_op = `ALU_XOR;
                        3'b101: alu_op = funct7[5] ? `ALU_SRA : `ALU_SRL;
                        3'b110: alu_op = `ALU_OR;
                        default: alu_op = `ALU_AND;
                    endcase
                    if (funct7[5] && funct3 != 3'b000 && funct3 != 3'b101) illegal = 1'b1;
                end else begin
                    illegal = 1'b1;
                end
            end
            `OP_FENCE: begin
                // FENCE is a no-op on this in-order, single-master core;
                // FENCE.I flushes the pipeline so modified code is re-fetched.
                if (funct3 == 3'b001) is_fencei = 1'b1;
                else if (funct3 != 3'b000) illegal = 1'b1;
            end
            `OP_SYSTEM: begin
                if (funct3 == 3'b000) begin
                    case (inst[31:7])
                        25'h0000000: is_ecall  = 1'b1;
                        25'h0002000: is_ebreak = 1'b1;
                        25'h0604000: is_mret   = 1'b1;   // 0x30200073
                        25'h020A000: ;                   // WFI 0x10500073 -> NOP
                        default:     illegal   = 1'b1;
                    endcase
                end else if (funct3 == 3'b100) begin
                    illegal = 1'b1;
                end else begin
                    is_csr    = 1'b1;
                    reg_write = 1'b1;
                    use_rs1   = ~funct3[2];          // CSRRx uses rs1, CSRRxI uses zimm
                    imm       = {27'd0, inst[19:15]}; // zimm
                end
            end
            default: illegal = 1'b1;
        endcase
    end
endmodule
`default_nettype wire
