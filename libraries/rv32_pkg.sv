// Shared types/constants for the RV32I core (Phase 1: base integer ISA only).
package rv32_pkg;

  parameter int XLEN = 32;

  // ---------------------------------------------------------------------
  // Opcodes (inst[6:0])
  // ---------------------------------------------------------------------
  typedef enum logic [6:0] {
    OPC_LOAD   = 7'b0000011,
    OPC_MISC_MEM = 7'b0001111,
    OPC_OP_IMM = 7'b0010011,
    OPC_AUIPC  = 7'b0010111,
    OPC_STORE  = 7'b0100011,
    OPC_OP     = 7'b0110011,
    OPC_LUI    = 7'b0110111,
    OPC_BRANCH = 7'b1100011,
    OPC_JALR   = 7'b1100111,
    OPC_JAL    = 7'b1101111,
    OPC_SYSTEM = 7'b1110011,
    OPC_AMO    = 7'b0101111,
    OPC_LOAD_FP  = 7'b0000111,
    OPC_STORE_FP = 7'b0100111,
    OPC_OP_FP    = 7'b1010011
  } opcode_e;

  // ---------------------------------------------------------------------
  // ALU operation encoding (decoded control signal, not raw funct bits)
  // ---------------------------------------------------------------------
  typedef enum logic [3:0] {
    ALU_ADD  = 4'h0,
    ALU_SUB  = 4'h1,
    ALU_SLL  = 4'h2,
    ALU_SLT  = 4'h3,
    ALU_SLTU = 4'h4,
    ALU_XOR  = 4'h5,
    ALU_SRL  = 4'h6,
    ALU_SRA  = 4'h7,
    ALU_OR   = 4'h8,
    ALU_AND  = 4'h9,
    ALU_PASS_B = 4'hA   // used for LUI (result = immediate)
  } alu_op_e;

  // ---------------------------------------------------------------------
  // Immediate format selector for imm_gen
  // ---------------------------------------------------------------------
  typedef enum logic [2:0] {
    IMM_I = 3'b000,
    IMM_S = 3'b001,
    IMM_B = 3'b010,
    IMM_U = 3'b011,
    IMM_J = 3'b100
  } imm_sel_e;

  // ---------------------------------------------------------------------
  // Operand A / B muxes for the EX stage
  // ---------------------------------------------------------------------
  typedef enum logic [1:0] {
    ALU_A_RS1 = 2'b00,
    ALU_A_PC  = 2'b01,
    ALU_A_ZERO = 2'b10
  } alu_a_sel_e;

  typedef enum logic [1:0] {
    ALU_B_RS2 = 2'b00,
    ALU_B_IMM = 2'b01,
    ALU_B_FOUR = 2'b10
  } alu_b_sel_e;

  // Result mux feeding the register file write port
  typedef enum logic [1:0] {
    WB_ALU  = 2'b00,
    WB_MEM  = 2'b01,
    WB_PC4  = 2'b10   // link register for JAL/JALR
  } wb_sel_e;

  // Branch comparison operation (funct3 of BRANCH opcode re-encoded)
  typedef enum logic [2:0] {
    BR_EQ  = 3'b000,
    BR_NE  = 3'b001,
    BR_LT  = 3'b100,
    BR_GE  = 3'b101,
    BR_LTU = 3'b110,
    BR_GEU = 3'b111,
    BR_NONE = 3'b010   // not a branch
  } branch_op_e;

  // Load/store width + signedness (mirrors funct3 encoding directly)
  typedef enum logic [2:0] {
    MEM_B  = 3'b000,
    MEM_H  = 3'b001,
    MEM_W  = 3'b010,
    MEM_BU = 3'b100,
    MEM_HU = 3'b101
  } mem_size_e;

  // M-extension operation (OP opcode, funct7 = 0000001). Values mirror
  // funct3 directly so the decoder can just cast it.
  typedef enum logic [2:0] {
    MD_MUL    = 3'b000,
    MD_MULH   = 3'b001,
    MD_MULHSU = 3'b010,
    MD_MULHU  = 3'b011,
    MD_DIV    = 3'b100,
    MD_DIVU   = 3'b101,
    MD_REM    = 3'b110,
    MD_REMU   = 3'b111
  } muldiv_op_e;

  // A-extension operation (OPC_AMO, funct5 = instr[31:27]). RV32A only
  // defines the .W (word) width, so there is no separate size field.
  typedef enum logic [3:0] {
    AMO_LR    = 4'h0,
    AMO_SC    = 4'h1,
    AMO_SWAP  = 4'h2,
    AMO_ADD   = 4'h3,
    AMO_XOR   = 4'h4,
    AMO_AND   = 4'h5,
    AMO_OR    = 4'h6,
    AMO_MIN   = 4'h7,
    AMO_MAX   = 4'h8,
    AMO_MINU  = 4'h9,
    AMO_MAXU  = 4'hA
  } amo_op_e;

  // F-extension operation, decoded from OPC_OP_FP's funct7 (+ funct3/rs2
  // where funct7 alone is ambiguous). Only ever consulted directly by
  // fp_unit.sv from a single pipeline hop (id_ex -> EX), never re-compared
  // after a second hop — see the project README's toolchain-notes section
  // for why that distinction matters on this Icarus build.
  typedef enum logic [4:0] {
    FP_ADD      = 5'd0,
    FP_SUB      = 5'd1,
    FP_MUL      = 5'd2,
    FP_DIV      = 5'd3,
    FP_SQRT     = 5'd4,
    FP_SGNJ     = 5'd5,
    FP_SGNJN    = 5'd6,
    FP_SGNJX    = 5'd7,
    FP_MIN      = 5'd8,
    FP_MAX      = 5'd9,
    FP_EQ       = 5'd10,
    FP_LT       = 5'd11,
    FP_LE       = 5'd12,
    FP_CLASS    = 5'd13,
    FP_CVT_W_S  = 5'd14,
    FP_CVT_WU_S = 5'd15,
    FP_CVT_S_W  = 5'd16,
    FP_CVT_S_WU = 5'd17,
    FP_MV_X_W   = 5'd18,
    FP_MV_W_X   = 5'd19
  } fp_op_e;

  // ---------------------------------------------------------------------
  // Control bundle produced by the decoder in ID, carried down the pipeline
  // ---------------------------------------------------------------------
  typedef struct packed {
    logic         reg_write;
    logic         mem_read;
    logic         mem_write;
    logic         branch;      // instruction is a conditional branch
    logic         jump;        // instruction is JAL or JALR
    logic         alu_src_a;   // 0 = rs1, 1 = pc   (kept 1-bit; ALU_A_ZERO unused in phase1)
    logic         alu_src_b;   // 0 = rs2, 1 = imm
    alu_op_e      alu_op;
    imm_sel_e     imm_sel;
    wb_sel_e      wb_sel;
    branch_op_e   branch_op;
    mem_size_e    mem_size;
    logic         is_muldiv;   // OP opcode with funct7=0000001 (M extension)
    muldiv_op_e   muldiv_op;
    logic         illegal;
  } ctrl_t;
  // is_amo/amo_op are carried as separate top-level pipeline-register
  // fields (see id_ex_t/ex_mem_t/mem_wb_t below), NOT inside ctrl_t: this
  // Icarus Verilog build has a width/offset bug matching amo_op_e case
  // labels and `!=` comparisons when that field sits deep inside this
  // already-large packed struct (see project README for the full story) —
  // moving it to a top-level field (same shallow-access pattern already
  // used successfully for rd_addr etc.) works around it.

  // ---------------------------------------------------------------------
  // Pipeline register payloads (5-stage in-order: IF -> ID -> EX -> MEM -> WB)
  // ---------------------------------------------------------------------
  typedef struct packed {
    logic [31:0] pc;
    logic [31:0] instr;
  } if_id_t;

  typedef struct packed {
    logic [31:0] pc;
    logic [31:0] pc4;
    logic [31:0] rs1_data;
    logic [31:0] rs2_data;
    logic [31:0] imm;
    logic [4:0]  rs1_addr;
    logic [4:0]  rs2_addr;
    logic [4:0]  rd_addr;
    logic        is_amo;
    logic        amo_is_lr;   // decided at decode time: avoids re-comparing a
    logic        amo_is_sc;   // pipelined amo_op later (see project README)
    amo_op_e     amo_op;      // only consulted by amo_alu's own 9-way select
    // F extension: rs1_addr/rs2_addr/rd_addr above are reused as FP register
    // indices too (same 5-bit namespace); these flags say which regfile each
    // operand/result actually belongs to for THIS instruction (decided once
    // at decode time, not re-derived from fp_op later — same reasoning as
    // amo_is_lr/amo_is_sc above).
    logic        is_fp;        // any F-extension instruction
    logic        rs1_is_int;   // this is_fp instruction's rs1 is an integer
                                // reg (FLW/FSW address, FCVT.S.*, FMV.W.X);
                                // rs2 is always FP whenever is_fp is set.
    logic        fp_reg_write; // result goes to the FP regfile, not integer
    fp_op_e      fp_op;
    logic [31:0] fp_rs1_data;
    logic [31:0] fp_rs2_data;
    ctrl_t       ctrl;
  } id_ex_t;

  typedef struct packed {
    logic [31:0] alu_result;
    logic [31:0] pc4;
    logic [31:0] store_data;
    logic [4:0]  rd_addr;
    logic        is_amo;
    logic        amo_is_lr;
    logic        amo_is_sc;
    amo_op_e     amo_op;
    logic        fp_reg_write;
    ctrl_t       ctrl;
  } ex_mem_t;

  typedef struct packed {
    logic [31:0] alu_result;
    logic [31:0] pc4;
    logic [31:0] mem_rdata;  // already width-selected + sign/zero extended,
                              // AMO/LR/SC/FP result already resolved by MEM stage
    logic [4:0]  rd_addr;
    logic        fp_reg_write;
    ctrl_t       ctrl;
  } mem_wb_t;

endpackage : rv32_pkg
