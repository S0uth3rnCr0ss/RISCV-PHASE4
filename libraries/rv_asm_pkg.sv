// Minimal RV32I "assembler": functions that build raw instruction words
// directly from the ISA field layout (independent of decoder.sv/imm_gen.sv)
// so integration testbenches can write readable hand-assembled programs.
package rv_asm_pkg;
  import rv32_pkg::*;

  function automatic logic [31:0] r_instr(input logic [6:0] funct7, input logic [4:0] rs2,
                                           input logic [4:0] rs1, input logic [2:0] funct3,
                                           input logic [4:0] rd, input logic [6:0] opcode);
    r_instr = {funct7, rs2, rs1, funct3, rd, opcode};
  endfunction

  function automatic logic [31:0] i_instr(input int imm, input logic [4:0] rs1,
                                           input logic [2:0] funct3, input logic [4:0] rd,
                                           input logic [6:0] opcode);
    i_instr = {imm[11:0], rs1, funct3, rd, opcode};
  endfunction

  function automatic logic [31:0] s_instr(input int imm, input logic [4:0] rs2,
                                           input logic [4:0] rs1, input logic [2:0] funct3,
                                           input logic [6:0] opcode);
    s_instr = {imm[11:5], rs2, rs1, funct3, imm[4:0], opcode};
  endfunction

  function automatic logic [31:0] b_instr(input int imm, input logic [4:0] rs2,
                                           input logic [4:0] rs1, input logic [2:0] funct3,
                                           input logic [6:0] opcode);
    b_instr = {imm[12], imm[10:5], rs2, rs1, funct3, imm[4:1], imm[11], opcode};
  endfunction

  function automatic logic [31:0] u_instr(input int imm20, input logic [4:0] rd,
                                           input logic [6:0] opcode);
    u_instr = {imm20[19:0], rd, opcode};
  endfunction

  function automatic logic [31:0] j_instr(input int imm, input logic [4:0] rd,
                                           input logic [6:0] opcode);
    j_instr = {imm[20], imm[10:1], imm[11], imm[19:12], rd, opcode};
  endfunction

  // ---- R-type mnemonics ----
  function automatic logic [31:0] add_(input logic [4:0] rd, rs1, rs2);
    add_ = r_instr(7'b0000000, rs2, rs1, 3'b000, rd, OPC_OP); endfunction
  function automatic logic [31:0] sub_(input logic [4:0] rd, rs1, rs2);
    sub_ = r_instr(7'b0100000, rs2, rs1, 3'b000, rd, OPC_OP); endfunction
  function automatic logic [31:0] sll_(input logic [4:0] rd, rs1, rs2);
    sll_ = r_instr(7'b0000000, rs2, rs1, 3'b001, rd, OPC_OP); endfunction
  function automatic logic [31:0] slt_(input logic [4:0] rd, rs1, rs2);
    slt_ = r_instr(7'b0000000, rs2, rs1, 3'b010, rd, OPC_OP); endfunction
  function automatic logic [31:0] sltu_(input logic [4:0] rd, rs1, rs2);
    sltu_ = r_instr(7'b0000000, rs2, rs1, 3'b011, rd, OPC_OP); endfunction
  function automatic logic [31:0] xor_(input logic [4:0] rd, rs1, rs2);
    xor_ = r_instr(7'b0000000, rs2, rs1, 3'b100, rd, OPC_OP); endfunction
  function automatic logic [31:0] srl_(input logic [4:0] rd, rs1, rs2);
    srl_ = r_instr(7'b0000000, rs2, rs1, 3'b101, rd, OPC_OP); endfunction
  function automatic logic [31:0] sra_(input logic [4:0] rd, rs1, rs2);
    sra_ = r_instr(7'b0100000, rs2, rs1, 3'b101, rd, OPC_OP); endfunction
  function automatic logic [31:0] or_(input logic [4:0] rd, rs1, rs2);
    or_ = r_instr(7'b0000000, rs2, rs1, 3'b110, rd, OPC_OP); endfunction
  function automatic logic [31:0] and_(input logic [4:0] rd, rs1, rs2);
    and_ = r_instr(7'b0000000, rs2, rs1, 3'b111, rd, OPC_OP); endfunction

  // ---- I-type arithmetic / shifts ----
  function automatic logic [31:0] addi(input logic [4:0] rd, rs1, input int imm);
    addi = i_instr(imm, rs1, 3'b000, rd, OPC_OP_IMM); endfunction
  function automatic logic [31:0] slti(input logic [4:0] rd, rs1, input int imm);
    slti = i_instr(imm, rs1, 3'b010, rd, OPC_OP_IMM); endfunction
  function automatic logic [31:0] sltiu(input logic [4:0] rd, rs1, input int imm);
    sltiu = i_instr(imm, rs1, 3'b011, rd, OPC_OP_IMM); endfunction
  function automatic logic [31:0] xori(input logic [4:0] rd, rs1, input int imm);
    xori = i_instr(imm, rs1, 3'b100, rd, OPC_OP_IMM); endfunction
  function automatic logic [31:0] ori(input logic [4:0] rd, rs1, input int imm);
    ori = i_instr(imm, rs1, 3'b110, rd, OPC_OP_IMM); endfunction
  function automatic logic [31:0] andi(input logic [4:0] rd, rs1, input int imm);
    andi = i_instr(imm, rs1, 3'b111, rd, OPC_OP_IMM); endfunction
  function automatic logic [31:0] slli(input logic [4:0] rd, rs1, input int shamt);
    slli = r_instr(7'b0000000, shamt[4:0], rs1, 3'b001, rd, OPC_OP_IMM); endfunction
  function automatic logic [31:0] srli(input logic [4:0] rd, rs1, input int shamt);
    srli = r_instr(7'b0000000, shamt[4:0], rs1, 3'b101, rd, OPC_OP_IMM); endfunction
  function automatic logic [31:0] srai(input logic [4:0] rd, rs1, input int shamt);
    srai = r_instr(7'b0100000, shamt[4:0], rs1, 3'b101, rd, OPC_OP_IMM); endfunction

  // ---- M extension (OP opcode, funct7 = 0000001) ----
  function automatic logic [31:0] mul(input logic [4:0] rd, rs1, rs2);
    mul = r_instr(7'b0000001, rs2, rs1, 3'b000, rd, OPC_OP); endfunction
  function automatic logic [31:0] mulh(input logic [4:0] rd, rs1, rs2);
    mulh = r_instr(7'b0000001, rs2, rs1, 3'b001, rd, OPC_OP); endfunction
  function automatic logic [31:0] mulhsu(input logic [4:0] rd, rs1, rs2);
    mulhsu = r_instr(7'b0000001, rs2, rs1, 3'b010, rd, OPC_OP); endfunction
  function automatic logic [31:0] mulhu(input logic [4:0] rd, rs1, rs2);
    mulhu = r_instr(7'b0000001, rs2, rs1, 3'b011, rd, OPC_OP); endfunction
  function automatic logic [31:0] div(input logic [4:0] rd, rs1, rs2);
    div = r_instr(7'b0000001, rs2, rs1, 3'b100, rd, OPC_OP); endfunction
  function automatic logic [31:0] divu(input logic [4:0] rd, rs1, rs2);
    divu = r_instr(7'b0000001, rs2, rs1, 3'b101, rd, OPC_OP); endfunction
  function automatic logic [31:0] rem(input logic [4:0] rd, rs1, rs2);
    rem = r_instr(7'b0000001, rs2, rs1, 3'b110, rd, OPC_OP); endfunction
  function automatic logic [31:0] remu(input logic [4:0] rd, rs1, rs2);
    remu = r_instr(7'b0000001, rs2, rs1, 3'b111, rd, OPC_OP); endfunction

  // ---- A extension (OPC_AMO, funct5 = instr[31:27], aq=rl=0) ----
  function automatic logic [31:0] amo_instr(input logic [4:0] funct5, input logic [4:0] rs2,
                                             input logic [4:0] rs1, input logic [4:0] rd);
    amo_instr = r_instr({funct5, 2'b00}, rs2, rs1, 3'b010, rd, OPC_AMO);
  endfunction

  function automatic logic [31:0] lr_w(input logic [4:0] rd, rs1);
    lr_w = amo_instr(5'b00010, 5'd0, rs1, rd); endfunction
  function automatic logic [31:0] sc_w(input logic [4:0] rd, rs1, rs2);
    sc_w = amo_instr(5'b00011, rs2, rs1, rd); endfunction
  function automatic logic [31:0] amoswap_w(input logic [4:0] rd, rs1, rs2);
    amoswap_w = amo_instr(5'b00001, rs2, rs1, rd); endfunction
  function automatic logic [31:0] amoadd_w(input logic [4:0] rd, rs1, rs2);
    amoadd_w = amo_instr(5'b00000, rs2, rs1, rd); endfunction
  function automatic logic [31:0] amoxor_w(input logic [4:0] rd, rs1, rs2);
    amoxor_w = amo_instr(5'b00100, rs2, rs1, rd); endfunction
  function automatic logic [31:0] amoand_w(input logic [4:0] rd, rs1, rs2);
    amoand_w = amo_instr(5'b01100, rs2, rs1, rd); endfunction
  function automatic logic [31:0] amoor_w(input logic [4:0] rd, rs1, rs2);
    amoor_w = amo_instr(5'b01000, rs2, rs1, rd); endfunction
  function automatic logic [31:0] amomin_w(input logic [4:0] rd, rs1, rs2);
    amomin_w = amo_instr(5'b10000, rs2, rs1, rd); endfunction
  function automatic logic [31:0] amomax_w(input logic [4:0] rd, rs1, rs2);
    amomax_w = amo_instr(5'b10100, rs2, rs1, rd); endfunction
  function automatic logic [31:0] amominu_w(input logic [4:0] rd, rs1, rs2);
    amominu_w = amo_instr(5'b11000, rs2, rs1, rd); endfunction
  function automatic logic [31:0] amomaxu_w(input logic [4:0] rd, rs1, rs2);
    amomaxu_w = amo_instr(5'b11100, rs2, rs1, rd); endfunction

  // ---- Loads / stores ----
  function automatic logic [31:0] lb(input logic [4:0] rd, rs1, input int imm);
    lb = i_instr(imm, rs1, 3'b000, rd, OPC_LOAD); endfunction
  function automatic logic [31:0] lh(input logic [4:0] rd, rs1, input int imm);
    lh = i_instr(imm, rs1, 3'b001, rd, OPC_LOAD); endfunction
  function automatic logic [31:0] lw(input logic [4:0] rd, rs1, input int imm);
    lw = i_instr(imm, rs1, 3'b010, rd, OPC_LOAD); endfunction
  function automatic logic [31:0] lbu(input logic [4:0] rd, rs1, input int imm);
    lbu = i_instr(imm, rs1, 3'b100, rd, OPC_LOAD); endfunction
  function automatic logic [31:0] lhu(input logic [4:0] rd, rs1, input int imm);
    lhu = i_instr(imm, rs1, 3'b101, rd, OPC_LOAD); endfunction

  function automatic logic [31:0] sb(input logic [4:0] rs2, rs1, input int imm);
    sb = s_instr(imm, rs2, rs1, 3'b000, OPC_STORE); endfunction
  function automatic logic [31:0] sh(input logic [4:0] rs2, rs1, input int imm);
    sh = s_instr(imm, rs2, rs1, 3'b001, OPC_STORE); endfunction
  function automatic logic [31:0] sw(input logic [4:0] rs2, rs1, input int imm);
    sw = s_instr(imm, rs2, rs1, 3'b010, OPC_STORE); endfunction

  // ---- Branches (imm is the byte offset from this instruction's own PC) ----
  function automatic logic [31:0] beq(input logic [4:0] rs1, rs2, input int imm);
    beq = b_instr(imm, rs2, rs1, 3'b000, OPC_BRANCH); endfunction
  function automatic logic [31:0] bne(input logic [4:0] rs1, rs2, input int imm);
    bne = b_instr(imm, rs2, rs1, 3'b001, OPC_BRANCH); endfunction
  function automatic logic [31:0] blt(input logic [4:0] rs1, rs2, input int imm);
    blt = b_instr(imm, rs2, rs1, 3'b100, OPC_BRANCH); endfunction
  function automatic logic [31:0] bge(input logic [4:0] rs1, rs2, input int imm);
    bge = b_instr(imm, rs2, rs1, 3'b101, OPC_BRANCH); endfunction
  function automatic logic [31:0] bltu(input logic [4:0] rs1, rs2, input int imm);
    bltu = b_instr(imm, rs2, rs1, 3'b110, OPC_BRANCH); endfunction
  function automatic logic [31:0] bgeu(input logic [4:0] rs1, rs2, input int imm);
    bgeu = b_instr(imm, rs2, rs1, 3'b111, OPC_BRANCH); endfunction

  // ---- Upper immediate / jumps ----
  function automatic logic [31:0] lui(input logic [4:0] rd, input int imm20);
    lui = u_instr(imm20, rd, OPC_LUI); endfunction
  function automatic logic [31:0] auipc(input logic [4:0] rd, input int imm20);
    auipc = u_instr(imm20, rd, OPC_AUIPC); endfunction
  function automatic logic [31:0] jal(input logic [4:0] rd, input int imm);
    jal = j_instr(imm, rd, OPC_JAL); endfunction
  function automatic logic [31:0] jalr(input logic [4:0] rd, rs1, input int imm);
    jalr = i_instr(imm, rs1, 3'b000, rd, OPC_JALR); endfunction

  function automatic logic [31:0] nop();
    nop = addi(5'd0, 5'd0, 0); endfunction

  // ---- F extension ----
  function automatic logic [31:0] flw(input logic [4:0] rd, rs1, input int imm);
    flw = i_instr(imm, rs1, 3'b010, rd, OPC_LOAD_FP); endfunction
  function automatic logic [31:0] fsw(input logic [4:0] rs2, rs1, input int imm);
    fsw = s_instr(imm, rs2, rs1, 3'b010, OPC_STORE_FP); endfunction

  function automatic logic [31:0] fadd_s(input logic [4:0] rd, rs1, rs2);
    fadd_s = r_instr(7'b0000000, rs2, rs1, 3'b000, rd, OPC_OP_FP); endfunction
  function automatic logic [31:0] fsub_s(input logic [4:0] rd, rs1, rs2);
    fsub_s = r_instr(7'b0000100, rs2, rs1, 3'b000, rd, OPC_OP_FP); endfunction
  function automatic logic [31:0] fmul_s(input logic [4:0] rd, rs1, rs2);
    fmul_s = r_instr(7'b0001000, rs2, rs1, 3'b000, rd, OPC_OP_FP); endfunction
  function automatic logic [31:0] fdiv_s(input logic [4:0] rd, rs1, rs2);
    fdiv_s = r_instr(7'b0001100, rs2, rs1, 3'b000, rd, OPC_OP_FP); endfunction
  function automatic logic [31:0] fsqrt_s(input logic [4:0] rd, rs1);
    fsqrt_s = r_instr(7'b0101100, 5'd0, rs1, 3'b000, rd, OPC_OP_FP); endfunction

  function automatic logic [31:0] fsgnj_s(input logic [4:0] rd, rs1, rs2);
    fsgnj_s = r_instr(7'b0010000, rs2, rs1, 3'b000, rd, OPC_OP_FP); endfunction
  function automatic logic [31:0] fsgnjn_s(input logic [4:0] rd, rs1, rs2);
    fsgnjn_s = r_instr(7'b0010000, rs2, rs1, 3'b001, rd, OPC_OP_FP); endfunction
  function automatic logic [31:0] fsgnjx_s(input logic [4:0] rd, rs1, rs2);
    fsgnjx_s = r_instr(7'b0010000, rs2, rs1, 3'b010, rd, OPC_OP_FP); endfunction

  function automatic logic [31:0] fmin_s(input logic [4:0] rd, rs1, rs2);
    fmin_s = r_instr(7'b0010100, rs2, rs1, 3'b000, rd, OPC_OP_FP); endfunction
  function automatic logic [31:0] fmax_s(input logic [4:0] rd, rs1, rs2);
    fmax_s = r_instr(7'b0010100, rs2, rs1, 3'b001, rd, OPC_OP_FP); endfunction

  function automatic logic [31:0] fcvt_w_s(input logic [4:0] rd, rs1);
    fcvt_w_s = r_instr(7'b1100000, 5'd0, rs1, 3'b000, rd, OPC_OP_FP); endfunction
  function automatic logic [31:0] fcvt_wu_s(input logic [4:0] rd, rs1);
    fcvt_wu_s = r_instr(7'b1100000, 5'd1, rs1, 3'b000, rd, OPC_OP_FP); endfunction
  function automatic logic [31:0] fmv_x_w(input logic [4:0] rd, rs1);
    fmv_x_w = r_instr(7'b1110000, 5'd0, rs1, 3'b000, rd, OPC_OP_FP); endfunction
  function automatic logic [31:0] fclass_s(input logic [4:0] rd, rs1);
    fclass_s = r_instr(7'b1110000, 5'd0, rs1, 3'b001, rd, OPC_OP_FP); endfunction

  function automatic logic [31:0] feq_s(input logic [4:0] rd, rs1, rs2);
    feq_s = r_instr(7'b1010000, rs2, rs1, 3'b010, rd, OPC_OP_FP); endfunction
  function automatic logic [31:0] flt_s(input logic [4:0] rd, rs1, rs2);
    flt_s = r_instr(7'b1010000, rs2, rs1, 3'b001, rd, OPC_OP_FP); endfunction
  function automatic logic [31:0] fle_s(input logic [4:0] rd, rs1, rs2);
    fle_s = r_instr(7'b1010000, rs2, rs1, 3'b000, rd, OPC_OP_FP); endfunction

  function automatic logic [31:0] fcvt_s_w(input logic [4:0] rd, rs1);
    fcvt_s_w = r_instr(7'b1101000, 5'd0, rs1, 3'b000, rd, OPC_OP_FP); endfunction
  function automatic logic [31:0] fcvt_s_wu(input logic [4:0] rd, rs1);
    fcvt_s_wu = r_instr(7'b1101000, 5'd1, rs1, 3'b000, rd, OPC_OP_FP); endfunction
  function automatic logic [31:0] fmv_w_x(input logic [4:0] rd, rs1);
    fmv_w_x = r_instr(7'b1111000, 5'd0, rs1, 3'b000, rd, OPC_OP_FP); endfunction

endpackage : rv_asm_pkg
