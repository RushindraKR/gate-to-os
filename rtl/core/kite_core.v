// =============================================================================
// kite_core.v -- Kite: 5-stage in-order pipelined RV32IM_Zicsr CPU (M + U mode)
// -----------------------------------------------------------------------------
//   IF  : PC, BTB lookup, synchronous instruction RAM (address = next PC)
//   ID  : decode, register read (write-through), load-use hazard detection
//   EX  : forwarding, ALU, branch resolution + BTB training, mul/div,
//         address checks (misalignment, user-mode base/bounds)
//   MEM : *commit point* -- traps, interrupts, CSR access, MRET and the
//         data-bus request all happen here, so every trap is precise
//   WB  : load alignment / sign-extension, register write, retirement
//
// Hazards
//   * RAW      : full forwarding MEM->EX and WB->EX
//   * load-use : 1 bubble (also for CSR reads, whose data appears in MEM)
//   * control  : BTB + 2-bit counters in IF, resolved in EX, 2-cycle penalty
//   * divide   : EX stalls for 33 cycles while the iterative divider runs
//   * traps / MRET / CSR writes / FENCE.I flush IF..EX and redirect from MEM
// =============================================================================
`timescale 1ns/1ps
`default_nettype none
`include "kite_defs.vh"

module kite_core #(
    parameter [31:0] RESET_PC  = 32'h8000_0000,
    parameter [31:0] IMEM_BASE = 32'h8000_0000,   // fetchable region
    parameter [31:0] IMEM_SIZE = 32'h0002_0000,
    parameter        BP_ENABLE = 1
) (
    input  wire        clk,
    input  wire        rst,

    // instruction port: synchronous read, data returned the next cycle
    output wire [31:0] imem_addr,
    input  wire [31:0] imem_rdata,

    // data port: request in MEM, read data returned the next cycle (WB)
    output wire [31:0] dmem_addr,
    output reg  [31:0] dmem_wdata,
    output reg  [3:0]  dmem_be,
    output wire        dmem_we,
    output wire        dmem_re,
    input  wire [31:0] dmem_rdata,
    input  wire        dmem_fault,    // combinational: address decodes to nothing

    // interrupts and time
    input  wire        irq_soft,
    input  wire        irq_timer,
    input  wire        irq_ext,
    input  wire [63:0] mtime,

    // retirement trace (simulation / co-simulation)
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
    // =========================================================================
    // forward declarations
    // =========================================================================
    wire        mem_flush;
    wire [31:0] mem_target;
    wire        ex_redirect;
    wire [31:0] ex_target;
    wire        stall_ex, stall_id;
    wire [1:0]  priv;
    wire [31:0] ux_base, ux_limit, ud_base, ud_limit;

    // =========================================================================
    // IF stage
    // =========================================================================
    reg  [31:0] pc_f;
    wire        bp_taken;
    wire [31:0] bp_target;
    reg  [31:0] pc_next;

    always @* begin
        if (rst)              pc_next = RESET_PC;
        else if (mem_flush)   pc_next = mem_target;
        else if (stall_ex)    pc_next = pc_f;
        else if (ex_redirect) pc_next = ex_target;
        else if (stall_id)    pc_next = pc_f;
        else if (bp_taken)    pc_next = bp_target;
        else                  pc_next = pc_f + 32'd4;
    end
    assign imem_addr = pc_next;

    always @(posedge clk) pc_f <= pc_next;

    wire in_imem  = (pc_f - IMEM_BASE) < IMEM_SIZE;
    wire in_ux_f  = (pc_f >= ux_base) && (pc_f < ux_limit);
    wire f_fault  = !in_imem || (priv == `PRIV_U && !in_ux_f);

    // IF/ID register
    reg        d_valid, d_pred_taken, d_fault;
    reg [31:0] d_pc, d_inst, d_pred_target;

    always @(posedge clk) begin
        if (rst || mem_flush || (ex_redirect && !stall_ex)) begin
            d_valid <= 1'b0;
        end else if (!(stall_ex || stall_id)) begin
            d_valid       <= 1'b1;
            d_pc          <= pc_f;
            d_inst        <= imem_rdata;
            d_pred_taken  <= bp_taken;
            d_pred_target <= bp_target;
            d_fault       <= f_fault;
        end
    end

    // =========================================================================
    // ID stage
    // =========================================================================
    wire [4:0]  dec_rs1, dec_rs2, dec_rd;
    wire [31:0] dec_imm;
    wire        dec_use_rs1, dec_use_rs2, dec_reg_write, dec_alu_b_imm;
    wire [3:0]  dec_alu_op;
    wire [1:0]  dec_alu_a_sel, dec_wb_sel;
    wire        dec_branch, dec_jal, dec_jalr, dec_load, dec_store, dec_md, dec_csr;
    wire        dec_ecall, dec_ebreak, dec_mret, dec_fencei, dec_illegal;

    kite_decode u_dec (
        .inst(d_inst), .rs1(dec_rs1), .rs2(dec_rs2), .rd(dec_rd), .imm(dec_imm),
        .use_rs1(dec_use_rs1), .use_rs2(dec_use_rs2), .reg_write(dec_reg_write),
        .alu_op(dec_alu_op), .alu_a_sel(dec_alu_a_sel), .alu_b_imm(dec_alu_b_imm),
        .wb_sel(dec_wb_sel), .is_branch(dec_branch), .is_jal(dec_jal), .is_jalr(dec_jalr),
        .is_load(dec_load), .is_store(dec_store), .is_md(dec_md), .is_csr(dec_csr),
        .is_ecall(dec_ecall), .is_ebreak(dec_ebreak), .is_mret(dec_mret),
        .is_fencei(dec_fencei), .illegal(dec_illegal)
    );

    // exceptions detected in IF/ID
    wire        d_exc = d_fault || dec_illegal || dec_ecall || dec_ebreak;
    reg  [4:0]  d_exc_cause;
    reg  [31:0] d_exc_val;
    always @* begin
        if (d_fault)          begin d_exc_cause = `EXC_INST_ACCESS; d_exc_val = d_pc;   end
        else if (dec_illegal) begin d_exc_cause = `EXC_ILLEGAL;     d_exc_val = d_inst; end
        else if (dec_ebreak)  begin d_exc_cause = `EXC_BREAKPOINT;  d_exc_val = d_pc;   end
        else                  begin
            d_exc_cause = (priv == `PRIV_U) ? `EXC_ECALL_U : `EXC_ECALL_M;
            d_exc_val   = 32'd0;
        end
    end

    // register file (write port driven from WB)
    wire        wb_we;
    wire [4:0]  wb_rd;
    wire [31:0] wb_value;
    wire [31:0] rf_rd1, rf_rd2;
    kite_regfile u_rf (
        .clk(clk), .ra1(dec_rs1), .ra2(dec_rs2), .rd1(rf_rd1), .rd2(rf_rd2),
        .we(wb_we), .wa(wb_rd), .wd(wb_value)
    );

    // ID/EX register
    reg        e_valid, e_exc, e_pred_taken;
    reg [4:0]  e_exc_cause;
    reg [31:0] e_exc_val;
    reg [31:0] e_pc, e_inst, e_imm, e_rs1v, e_rs2v, e_pred_target;
    reg [4:0]  e_rs1, e_rs2, e_rd;
    reg        e_use_rs1, e_use_rs2, e_reg_write, e_alu_b_imm;
    reg [3:0]  e_alu_op;
    reg [1:0]  e_alu_a_sel, e_wb_sel;
    reg        e_branch, e_jal, e_jalr, e_load, e_store, e_md, e_csr, e_mret, e_fencei;

    // load-use / CSR-use hazard: producer in EX whose data only exists in WB
    assign stall_id = d_valid && !d_exc && e_valid && (e_load || e_csr) && e_rd != 5'd0 &&
                      ((dec_use_rs1 && dec_rs1 == e_rd) || (dec_use_rs2 && dec_rs2 == e_rd));

    wire ok = !d_exc;     // squash all side-effects of an excepting instruction
    always @(posedge clk) begin
        if (rst || mem_flush) begin
            e_valid <= 1'b0;
        end else if (stall_ex) begin
            // hold
        end else if (ex_redirect || stall_id || !d_valid) begin
            e_valid <= 1'b0;
        end else begin
            e_valid       <= 1'b1;
            e_pc          <= d_pc;
            e_inst        <= d_inst;
            e_imm         <= dec_imm;
            e_rs1v        <= rf_rd1;
            e_rs2v        <= rf_rd2;
            e_rs1         <= dec_rs1;
            e_rs2         <= dec_rs2;
            e_rd          <= dec_rd;
            e_use_rs1     <= dec_use_rs1 & ok;
            e_use_rs2     <= dec_use_rs2 & ok;
            e_reg_write   <= dec_reg_write & ok;
            e_alu_op      <= dec_alu_op;
            e_alu_a_sel   <= dec_alu_a_sel;
            e_alu_b_imm   <= dec_alu_b_imm;
            e_wb_sel      <= dec_wb_sel;
            e_branch      <= dec_branch & ok;
            e_jal         <= dec_jal & ok;
            e_jalr        <= dec_jalr & ok;
            e_load        <= dec_load & ok;
            e_store       <= dec_store & ok;
            e_md          <= dec_md & ok;
            e_csr         <= dec_csr & ok;
            e_mret        <= dec_mret & ok;
            e_fencei      <= dec_fencei & ok;
            e_exc         <= d_exc;
            e_exc_cause   <= d_exc_cause;
            e_exc_val     <= d_exc_val;
            e_pred_taken  <= d_pred_taken;
            e_pred_target <= d_pred_target;
        end
    end

    // =========================================================================
    // EX stage
    // =========================================================================
    // EX/MEM register (declared here for forwarding)
    reg        m_valid, m_exc, m_reg_write, m_load, m_store, m_csr, m_csr_wr, m_mret, m_fencei;
    reg [4:0]  m_exc_cause, m_rd;
    reg [31:0] m_exc_val, m_pc, m_inst, m_result, m_store_data, m_csr_src;
    reg [2:0]  m_funct3;

    // forwarding
    wire m_fwd_ok = m_valid && m_reg_write && m_rd != 5'd0 && !m_load && !m_csr;
    wire [31:0] fwd_a = (m_fwd_ok && m_rd == e_rs1) ? m_result :
                        (wb_we && wb_rd == e_rs1)   ? wb_value : e_rs1v;
    wire [31:0] fwd_b = (m_fwd_ok && m_rd == e_rs2) ? m_result :
                        (wb_we && wb_rd == e_rs2)   ? wb_value : e_rs2v;

    wire [31:0] alu_a = (e_alu_a_sel == 2'd1) ? e_pc :
                        (e_alu_a_sel == 2'd2) ? 32'd0 : fwd_a;
    wire [31:0] alu_b = e_alu_b_imm ? e_imm : fwd_b;
    wire [31:0] alu_y;

`ifdef KITE_GATE_ALU
    gate_alu u_alu (.op(e_alu_op), .a(alu_a), .b(alu_b), .y(alu_y));
`else
    kite_alu u_alu (.op(e_alu_op), .a(alu_a), .b(alu_b), .y(alu_y));
`endif

    // mul / div
    wire [31:0] md_y;
    kite_muldiv u_md (
        .clk(clk), .rst(rst), .valid(e_valid && e_md), .kill(mem_flush),
        .funct3(e_inst[14:12]), .a(fwd_a), .b(fwd_b), .result(md_y), .stall(stall_ex)
    );

    // branch resolution
    wire [2:0] e_f3 = e_inst[14:12];
    reg br_cond;
    always @* begin
        case (e_f3)
            3'b000:  br_cond = (fwd_a == fwd_b);
            3'b001:  br_cond = (fwd_a != fwd_b);
            3'b100:  br_cond = ($signed(fwd_a) <  $signed(fwd_b));
            3'b101:  br_cond = ($signed(fwd_a) >= $signed(fwd_b));
            3'b110:  br_cond = (fwd_a <  fwd_b);
            default: br_cond = (fwd_a >= fwd_b);
        endcase
    end
    wire        e_taken    = e_jal || e_jalr || (e_branch && br_cond);
    wire [31:0] e_pc4      = e_pc + 32'd4;
    wire [31:0] e_br_tgt   = e_jalr ? ((fwd_a + e_imm) & ~32'd1) : (e_pc + e_imm);
    wire [31:0] e_next     = e_taken ? e_br_tgt : e_pc4;
    wire [31:0] e_pred_nxt = e_pred_taken ? e_pred_target : e_pc4;
    wire        e_tgt_mis  = e_taken && e_br_tgt[1];      // target not word aligned

    // memory address checks
    wire [31:0] e_addr = alu_y;
    wire e_mis = (e_f3[1:0] == 2'b01 && e_addr[0]) ||
                 (e_f3[1:0] == 2'b10 && e_addr[1:0] != 2'b00);
    wire in_ud = (e_addr >= ud_base) && (e_addr < ud_limit);
    wire in_ux = (e_addr >= ux_base) && (e_addr < ux_limit);
    wire e_bounds_ld = (priv == `PRIV_U) && !(in_ud || in_ux);
    wire e_bounds_st = (priv == `PRIV_U) && !in_ud;

    reg        ex_exc;
    reg [4:0]  ex_exc_cause;
    reg [31:0] ex_exc_val;
    always @* begin
        ex_exc = 1'b1; ex_exc_cause = e_exc_cause; ex_exc_val = e_exc_val;
        if (e_exc) ;
        else if (e_tgt_mis)             begin ex_exc_cause = `EXC_INST_MISALIGN;  ex_exc_val = e_br_tgt; end
        else if (e_load && e_mis)       begin ex_exc_cause = `EXC_LOAD_MISALIGN;  ex_exc_val = e_addr;   end
        else if (e_store && e_mis)      begin ex_exc_cause = `EXC_STORE_MISALIGN; ex_exc_val = e_addr;   end
        else if (e_load && e_bounds_ld) begin ex_exc_cause = `EXC_LOAD_ACCESS;    ex_exc_val = e_addr;   end
        else if (e_store && e_bounds_st)begin ex_exc_cause = `EXC_STORE_ACCESS;   ex_exc_val = e_addr;   end
        else ex_exc = 1'b0;
    end

    // Timing: the redirect deliberately ignores ex_exc (which depends on the ALU
    // address result). Redirecting a faulting instruction is harmless because
    // its trap in MEM flushes the redirected fetch anyway.
    assign ex_redirect = e_valid && !stall_ex && (e_next != e_pred_nxt);
    assign ex_target   = e_next;

    kite_bpu #(.ENABLE(BP_ENABLE)) u_bpu (
        .clk(clk), .rst(rst),
        .pc(pc_f), .pred_taken(bp_taken), .pred_target(bp_target),
        .upd_en(e_valid && !ex_exc && !stall_ex && !mem_flush && (e_branch || e_jal || e_jalr)),
        .upd_pc(e_pc), .upd_jump(e_jal || e_jalr), .upd_taken(e_taken), .upd_target(e_br_tgt)
    );

    wire [31:0] e_result = (e_wb_sel == `WB_PC4) ? e_pc4 :
                           (e_wb_sel == `WB_MD)  ? md_y  : alu_y;

    always @(posedge clk) begin
        if (rst || mem_flush || stall_ex) begin
            m_valid <= 1'b0;
        end else begin
            m_valid      <= e_valid;
            m_pc         <= e_pc;
            m_inst       <= e_inst;
            m_result     <= e_result;
            m_rd         <= e_rd;
            m_reg_write  <= e_reg_write & !ex_exc;
            m_load       <= e_load  & !ex_exc;
            m_store      <= e_store & !ex_exc;
            m_csr        <= e_csr   & !ex_exc;
            m_csr_wr     <= (e_f3[1:0] == 2'b01) || (e_inst[19:15] != 5'd0);
            m_csr_src    <= e_use_rs1 ? fwd_a : e_imm;
            m_mret       <= e_mret & !ex_exc;
            m_fencei     <= e_fencei & !ex_exc;
            m_funct3     <= e_f3;
            m_store_data <= fwd_b;
            m_exc        <= ex_exc;
            m_exc_cause  <= ex_exc_cause;
            m_exc_val    <= ex_exc_val;
        end
    end

    // =========================================================================
    // MEM stage (commit point)
    // =========================================================================
    wire [31:0] csr_rdata;
    wire        csr_illegal;
    wire        irq_pending;
    wire [31:0] irq_cause, trap_vector, mepc;

    wire m_mem      = m_load || m_store;
    wire m_csr_bad  = m_csr && csr_illegal;
    wire m_mret_bad = m_mret && priv != `PRIV_M;
    wire m_bus_bad  = m_mem && dmem_fault;

    wire take_irq   = m_valid && irq_pending;
    wire take_exc   = m_valid && (m_exc || m_csr_bad || m_mret_bad || m_bus_bad);
    wire trap_take  = take_irq || take_exc;

    reg [31:0] trap_cause, trap_val;
    always @* begin
        if (take_irq)                 begin trap_cause = irq_cause;                 trap_val = 32'd0;    end
        else if (m_exc)               begin trap_cause = {27'd0, m_exc_cause};      trap_val = m_exc_val; end
        else if (m_csr_bad || m_mret_bad) begin trap_cause = {27'd0, `EXC_ILLEGAL}; trap_val = m_inst;   end
        else                          begin trap_cause = {27'd0, m_load ? `EXC_LOAD_ACCESS : `EXC_STORE_ACCESS};
                                            trap_val   = m_result; end
    end

    wire mret_take  = m_valid && m_mret && !trap_take;
    wire csr_commit = m_valid && m_csr  && !trap_take;
    wire refetch    = m_valid && !trap_take && ((m_csr && m_csr_wr) || m_fencei);

    assign mem_flush  = trap_take || mret_take || refetch;
    assign mem_target = trap_take ? trap_vector : mret_take ? mepc : (m_pc + 32'd4);

    // data bus request
    assign dmem_addr = m_result;
    assign dmem_we   = m_valid && m_store && !trap_take;
    assign dmem_re   = m_valid && m_load  && !trap_take;
    always @* begin
        case (m_funct3[1:0])
            2'b00: begin dmem_wdata = {4{m_store_data[7:0]}};  dmem_be = 4'b0001 << m_result[1:0]; end
            2'b01: begin dmem_wdata = {2{m_store_data[15:0]}}; dmem_be = m_result[1] ? 4'b1100 : 4'b0011; end
            default: begin dmem_wdata = m_store_data;          dmem_be = 4'b1111; end
        endcase
    end

    // events for performance counters
    wire ev_retire;

    kite_csr u_csr (
        .clk(clk), .rst(rst),
        .csr_en(csr_commit), .csr_addr(m_inst[31:20]), .csr_op(m_funct3[1:0]),
        .csr_wr(m_csr_wr), .csr_src(m_csr_src), .csr_rdata(csr_rdata), .csr_illegal(csr_illegal),
        .trap_take(trap_take), .trap_cause(trap_cause), .trap_pc(m_pc), .trap_val(trap_val),
        .mret_take(mret_take), .trap_vector(trap_vector), .mepc_out(mepc),
        .priv(priv), .irq_pending(irq_pending), .irq_cause(irq_cause),
        .ux_base(ux_base), .ux_limit(ux_limit), .ud_base(ud_base), .ud_limit(ud_limit),
        .irq_soft(irq_soft), .irq_timer(irq_timer), .irq_ext(irq_ext), .mtime(mtime),
        .retire(ev_retire), .ev_mispredict(ex_redirect && !mem_flush),
        .ev_hazard(stall_id && !stall_ex && !mem_flush), .ev_divstall(stall_ex && !mem_flush)
    );

    // MEM/WB register
    reg        w_valid, w_reg_write, w_load;
    reg [4:0]  w_rd;
    reg [31:0] w_pc, w_inst, w_result;
    reg [2:0]  w_funct3;
    reg [1:0]  w_off;

    always @(posedge clk) begin
        if (rst) begin
            w_valid <= 1'b0;
        end else begin
            w_valid     <= m_valid && !trap_take;
            w_pc        <= m_pc;
            w_inst      <= m_inst;
            w_rd        <= m_rd;
            w_reg_write <= m_reg_write;
            w_load      <= m_load;
            w_result    <= m_csr ? csr_rdata : m_result;
            w_funct3    <= m_funct3;
            w_off       <= m_result[1:0];
        end
    end

    // =========================================================================
    // WB stage
    // =========================================================================
    wire [31:0] ld_sh = dmem_rdata >> {w_off, 3'b000};
    reg  [31:0] ld_val;
    always @* begin
        case (w_funct3)
            3'b000:  ld_val = {{24{ld_sh[7]}},  ld_sh[7:0]};
            3'b001:  ld_val = {{16{ld_sh[15]}}, ld_sh[15:0]};
            3'b100:  ld_val = {24'd0, ld_sh[7:0]};
            3'b101:  ld_val = {16'd0, ld_sh[15:0]};
            default: ld_val = dmem_rdata;
        endcase
    end

    assign wb_value  = w_load ? ld_val : w_result;
    assign wb_rd     = w_rd;
    assign wb_we     = w_valid && w_reg_write && w_rd != 5'd0;
    assign ev_retire = w_valid;

    // trace
    assign trace_valid      = w_valid;
    assign trace_pc         = w_pc;
    assign trace_inst       = w_inst;
    assign trace_rd_we      = wb_we;
    assign trace_rd         = w_rd;
    assign trace_rd_val     = wb_value;
    assign trace_trap       = trap_take;
    assign trace_trap_cause = trap_cause;
    assign trace_trap_pc    = m_pc;
endmodule
`default_nettype wire
