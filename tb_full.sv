// =============================================================================
// tb_rv32i_core_combined.sv : full testbench for rv32i_core
//
//  * ONE interleaved program built from the three original programs
//      A = RV32I + M (tb_rv32i_core), B = A extension (tb_rv32i_core_amo),
//      C = F extension (tb_rv32i_core_fp)
//    170 words (169 + halt). Integer results are spilled with SW to 0x600.. and
//    read back with check_mem, FP results are checked in the FP register file.
//    Register numbers in the instruction comments are the ORIGINAL ones; the
//    physical registers were renamed so the three programs can share one core.
//  * MEMORY CHECKERS for instruction and data memory:
//      check_imem, check_imem_intact, check_imem_fetch   (instruction memory)
//      check_dmem, check_dmem_bytes, check_dmem_write,
//      check_dmem_shadow                                  (data memory)
//  * 80 result checks + 8 instruction-word checks + 12 data-memory checks.
//
// Data memory map used by the program:
//   0x400..0x40F  program A      0x440..0x457  program B
//   0x480         program C      0x600..0x6F3  spill words (61 results)
// =============================================================================
module tb_rv32i_core_combined;
  import rv32_pkg::*;
  import rv_asm_pkg::*;

  logic clk = 0;
  logic reset;

  logic [31:0] imem_addr, imem_rdata;
  logic [31:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic [3:0]  dmem_byte_en;
  logic        dmem_we;

  int errors = 0;
  int checks = 0;

  always #5 clk = ~clk;

  rv32i_core dut (
      .clk(clk), .reset(reset),
      .imem_addr(imem_addr), .imem_rdata(imem_rdata),
      .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata),
      .dmem_byte_en(dmem_byte_en), .dmem_we(dmem_we), .dmem_rdata(dmem_rdata)
  );

  sram_model #(.DEPTH_WORDS(1024)) u_imem (
      .clk(clk), .addr(imem_addr), .wdata(32'b0), .byte_en(4'b0), .we(1'b0),
      .rdata(imem_rdata)
  );

  sram_model #(.DEPTH_WORDS(1024)) u_dmem (
      .clk(clk), .addr(dmem_addr), .wdata(dmem_wdata), .byte_en(dmem_byte_en),
      .we(dmem_we), .rdata(dmem_rdata)
  );

  // ---------------- register / spilled-result checkers ----------------
  task automatic check_reg(input int idx, input logic [31:0] exp, input string name);
    checks++;
    if (dut.u_regfile.regs[idx] !== exp) begin
      errors++;
      $display("FAIL[%0d] %s: x%0d=%h expected=%h", checks, name, idx,
                dut.u_regfile.regs[idx], exp);
    end
  endtask

  task automatic check_fp(input int idx, input logic [31:0] exp, input string name);
    checks++;
    if (dut.u_fp_regfile.regs[idx] !== exp) begin
      errors++;
      $display("FAIL[%0d] %s: f%0d=%h expected=%h", checks, name, idx,
                dut.u_fp_regfile.regs[idx], exp);
    end
  endtask

  // a spilled integer result: one word of data memory
  task automatic check_mem(input logic [31:0] addr, input logic [31:0] exp, input string name);
    checks++;
    if (u_dmem.mem[addr >> 2] !== exp) begin
      errors++;
      $display("FAIL[%0d] %s: mem[%h]=%h expected=%h", checks, name, addr,
                u_dmem.mem[addr >> 2], exp);
    end
  endtask

  // ======================= MEMORY CHECKERS =======================
  localparam int PROG_WORDS = 170;                 // program = words 0..169 (word 169 is the halt loop)

  logic [31:0] imem_golden [0:1023];               // copy of the program taken right after loading
  logic [31:0] dmem_shadow [0:1023];               // dmem as rebuilt from the observed write bus
  logic        mon_en      = 0;                    // monitors run only while this is 1
  int          imem_fetches = 0;
  int          dmem_writes  = 0;

  // ---------------- INSTRUCTION MEMORY ----------------
  // 1) one instruction word must equal the expected encoding
  task automatic check_imem(input int idx, input logic [31:0] exp, input string name);
    checks++;
    if (u_imem.mem[idx] !== exp) begin
      errors++;
      $display("FAIL[%0d] imem %s: mem[%0d]=%h expected=%h", checks, name, idx, u_imem.mem[idx], exp);
    end
  endtask

  // 2) program must not change during the run
  task automatic snapshot_imem();                  // call right after the program is loaded
    for (int i = 0; i < 1024; i++) imem_golden[i] = u_imem.mem[i];
  endtask

  task automatic check_imem_intact();              // call after the run
    int bad = 0;
    for (int i = 0; i < 1024; i++)
      if (u_imem.mem[i] !== imem_golden[i]) begin
        bad++;
        if (bad <= 4) $display("imem word %0d changed: %h -> %h", i, imem_golden[i], u_imem.mem[i]);
      end
    checks++;
    if (bad != 0) begin errors++; $display("FAIL[%0d] imem: %0d word(s) changed during the run", checks, bad); end
  endtask

  // 3) fetch monitor: called every clock while the core runs
  task automatic check_imem_fetch();
    imem_fetches++;
    if (^imem_addr === 1'bx) begin
      errors++; $display("FAIL imem fetch: X on imem_addr at %0t", $time);
    end else begin
      if (imem_addr[1:0] != 2'b00) begin
        errors++; $display("FAIL imem fetch: misaligned pc %h at %0t", imem_addr, $time);
      end
      if (imem_addr[31:2] > PROG_WORDS + 1) begin   // 2 words of slack for fetches behind the halt loop
        errors++; $display("FAIL imem fetch: pc %h ran past the program at %0t", imem_addr, $time);
      end
      if (imem_rdata !== u_imem.mem[imem_addr[31:2]]) begin
        errors++; $display("FAIL imem fetch: rdata %h != mem[%0d]=%h at %0t",
                           imem_rdata, imem_addr[31:2], u_imem.mem[imem_addr[31:2]], $time);
      end
      if (imem_addr[31:2] < PROG_WORDS && ^imem_rdata === 1'bx) begin
        errors++; $display("FAIL imem fetch: X instruction at pc %h at %0t", imem_addr, $time);
      end
    end
  endtask

  // ---------------- DATA MEMORY ----------------
  // 1) whole word / selected byte lanes (be[i] = 1 checks byte i)
  task automatic check_dmem(input logic [31:0] addr, input logic [31:0] exp, input string name);
    checks++;
    if (u_dmem.mem[addr >> 2] !== exp) begin
      errors++;
      $display("FAIL[%0d] dmem %s: mem[%h]=%h expected=%h", checks, name, addr, u_dmem.mem[addr >> 2], exp);
    end
  endtask

  task automatic check_dmem_bytes(input logic [31:0] addr, input logic [31:0] exp,
                                  input logic [3:0] be, input string name);
    logic [31:0] mask;
    mask = {{8{be[3]}}, {8{be[2]}}, {8{be[1]}}, {8{be[0]}}};
    checks++;
    if ((u_dmem.mem[addr >> 2] & mask) !== (exp & mask)) begin
      errors++;
      $display("FAIL[%0d] dmem %s: mem[%h]=%h expected=%h (lanes %b)", checks, name, addr,
               u_dmem.mem[addr >> 2], exp, be);
    end
  endtask

  // 2) addresses this program is allowed to write
  function automatic bit dmem_addr_allowed(input logic [31:0] a);
    return (a >= 32'h400 && a <= 32'h40F) ||       // program A data words
           (a >= 32'h440 && a <= 32'h457) ||       // program B data words
           (a >= 32'h480 && a <= 32'h483) ||       // program C data word
           (a >= 32'h600 && a <= 32'h6F3);         // spill words (61 results)
  endfunction

  // 3) write monitor: called every clock while the core runs
  task automatic check_dmem_write();
    if (dmem_we) begin
      dmem_writes++;
      if (^{dmem_addr, dmem_wdata, dmem_byte_en} === 1'bx) begin
        errors++; $display("FAIL dmem write: X on addr/data/byte_en at %0t", $time);
      end else begin
        case (dmem_byte_en)
          4'b0001, 4'b0010, 4'b0100, 4'b1000:      // byte: lane must match addr[1:0]
            if (dmem_byte_en !== (4'b0001 << dmem_addr[1:0])) begin
              errors++; $display("FAIL dmem write: byte lane %b != addr %h at %0t", dmem_byte_en, dmem_addr, $time);
            end
          4'b0011, 4'b1100:                         // halfword: addr[0]=0, lane matches addr[1]
            if (dmem_addr[0] || dmem_byte_en !== (dmem_addr[1] ? 4'b1100 : 4'b0011)) begin
              errors++; $display("FAIL dmem write: halfword lane %b != addr %h at %0t", dmem_byte_en, dmem_addr, $time);
            end
          4'b1111:                                  // word: aligned
            if (dmem_addr[1:0] != 2'b00) begin
              errors++; $display("FAIL dmem write: misaligned word write %h at %0t", dmem_addr, $time);
            end
          default: begin
            errors++; $display("FAIL dmem write: illegal byte_en %b at %0t", dmem_byte_en, $time);
          end
        endcase
        if (!dmem_addr_allowed(dmem_addr)) begin
          errors++; $display("FAIL dmem write: unexpected address %h at %0t (wrong-path or wrong-address store)",
                             dmem_addr, $time);
        end else begin
          for (int i = 0; i < 4; i++)               // mirror the write into the shadow, lane by lane
            if (dmem_byte_en[i]) dmem_shadow[dmem_addr[31:2]][8*i +: 8] = dmem_wdata[8*i +: 8];
        end
      end
    end
  endtask

  // 4) memory array must equal what the write bus said was written
  task automatic check_dmem_shadow();
    int bad = 0;
    for (int i = 0; i < 1024; i++)
      if (u_dmem.mem[i] !== dmem_shadow[i]) begin
        bad++;
        if (bad <= 4) $display("dmem word %0d: memory=%h shadow=%h", i, u_dmem.mem[i], dmem_shadow[i]);
      end
    checks++;
    if (bad != 0) begin errors++; $display("FAIL[%0d] dmem: %0d word(s) differ from the write-bus shadow", checks, bad); end
  endtask

  // hook: runs both monitors every clock
  always @(posedge clk) if (mon_en && !reset) begin
    check_imem_fetch();
    check_dmem_write();
  end
  // ======================= END MEMORY CHECKERS =======================

  initial begin
    // ======================= INSTRUCTIONS (170 words) =======================
    u_imem.mem[0] = addi(5'd1, 5'd0, 100);          // [A#0] x1 = 100
    u_imem.mem[1] = addi(5'd2, 5'd1, 50);           // [A#1] x2 = 150  (EX/MEM fwd of x1)
    u_imem.mem[2] = add_(5'd3, 5'd2, 5'd1);         // [A#2] x3 = 250  (fwd x2 EX/MEM, x1 MEM/WB)
    u_imem.mem[3] = sub_(5'd4, 5'd3, 5'd1);         // [A#3] x4 = 150
    u_imem.mem[4] = sw(5'd3, 5'd0, 32'h400);        // [A#4] mem[0..3] = 250 (address relocated)
    u_imem.mem[5] = lw(5'd5, 5'd0, 32'h400);        // [A#5] x5 = 250 (address relocated)
    u_imem.mem[6] = addi(5'd6, 5'd5, 1);            // [A#6] x6 = 251  (load-use stall)
    u_imem.mem[7] = sw(5'd3, 5'd0, 32'h600);        // [spill] spill A.x3 -> mem[0x600]
    u_imem.mem[8] = sw(5'd4, 5'd0, 32'h604);        // [spill] spill A.x4 -> mem[0x604]
    u_imem.mem[9] = sw(5'd5, 5'd0, 32'h608);        // [spill] spill A.x5 -> mem[0x608]
    u_imem.mem[10] = sw(5'd6, 5'd0, 32'h60C);       // [spill] spill A.x6 -> mem[0x60C]
    u_imem.mem[11] = addi(5'd3, 5'd0, 32'h440);     // [B#0] x1 = 0x0  (addr A: LR/SC success) (address relocated)
    u_imem.mem[12] = addi(5'd4, 5'd0, 32'h444);     // [B#1] x2 = 0x4  (addr B: unrelated store) (address relocated)
    u_imem.mem[13] = addi(5'd5, 5'd0, 32'h480);     // [C#0] x1 = address base (address relocated)
    u_imem.mem[14] = sb(5'd1, 5'd0, 32'h408);       // [A#7] mem byte[8]  = 0x64 (address relocated)
    u_imem.mem[15] = lb(5'd6, 5'd0, 32'h408);       // [A#8] x7 = 100 (address relocated)
    u_imem.mem[16] = sw(5'd6, 5'd0, 32'h610);       // [spill] spill A.x7 -> mem[0x610]
    u_imem.mem[17] = addi(5'd6, 5'd0, -1);          // [A#9] x8 = 0xFFFFFFFF
    u_imem.mem[18] = sb(5'd6, 5'd0, 32'h409);       // [A#10] mem byte[9]  = 0xFF (address relocated)
    u_imem.mem[19] = lbu(5'd7, 5'd0, 32'h409);      // [A#11] x9 = 255 (address relocated)
    u_imem.mem[20] = sw(5'd7, 5'd0, 32'h614);       // [spill] spill A.x9 -> mem[0x614]
    u_imem.mem[21] = addi(5'd7, 5'd0, 32'h448);     // [B#2] x3 = 0x8  (addr C: mismatched SC target) (address relocated)
    u_imem.mem[22] = addi(5'd8, 5'd0, 32'h44C);     // [B#3] x4 = 0xC  (addr D: AMOSWAP) (address relocated)
    u_imem.mem[23] = addi(5'd9, 5'd0, 4);           // [C#1]
    u_imem.mem[24] = fcvt_s_w(5'd1, 5'd9);          // [C#2] f1 = 4.0
    u_imem.mem[25] = addi(5'd9, 5'd0, 3);           // [C#3]
    u_imem.mem[26] = fcvt_s_w(5'd2, 5'd9);          // [C#4] f2 = 3.0
    u_imem.mem[27] = fadd_s(5'd3, 5'd1, 5'd2);      // [C#5] f3 = 7.0
    u_imem.mem[28] = fsub_s(5'd4, 5'd1, 5'd2);      // [C#6] f4 = 1.0
    u_imem.mem[29] = fmul_s(5'd5, 5'd1, 5'd2);      // [C#7] f5 = 12.0
    u_imem.mem[30] = addi(5'd9, 5'd0, 32'h450);     // [B#4] x5 = 0x10 (addr E: AMOADD) (address relocated)
    u_imem.mem[31] = fdiv_s(5'd6, 5'd1, 5'd2);      // [C#8] f6 = 4/3
    u_imem.mem[32] = fsqrt_s(5'd7, 5'd1);           // [C#9] f7 = 2.0
    u_imem.mem[33] = addi(5'd10, 5'd0, -2);         // [C#10]
    u_imem.mem[34] = fcvt_s_w(5'd9, 5'd10);         // [C#11] f9 = -2.0
    u_imem.mem[35] = fsgnj_s(5'd10, 5'd1, 5'd9);    // [C#12] f10 = -4.0
    u_imem.mem[36] = fsgnjn_s(5'd11, 5'd1, 5'd9);   // [C#13] f11 = 4.0
    u_imem.mem[37] = fsgnjx_s(5'd12, 5'd1, 5'd9);   // [C#14] f12 = -4.0
    u_imem.mem[38] = fmin_s(5'd13, 5'd1, 5'd9);     // [C#15] f13 = -2.0
    u_imem.mem[39] = addi(5'd10, 5'd0, 32'h454);    // [B#5] x6 = 0x14 (unused spare address) (address relocated)
    u_imem.mem[40] = lb(5'd11, 5'd0, 32'h409);      // [A#12] x10 = -1 (address relocated)
    u_imem.mem[41] = sw(5'd11, 5'd0, 32'h618);      // [spill] spill A.x10 -> mem[0x618]
    u_imem.mem[42] = addi(5'd11, 5'd0, 111);        // [B#6]
    u_imem.mem[43] = sw(5'd11, 5'd8, 0);            // [B#7] mem[0xC] = 111
    u_imem.mem[44] = sh(5'd6, 5'd0, 32'h40C);       // [A#13] mem half[12] = 0xFFFF (address relocated)
    u_imem.mem[45] = lhu(5'd11, 5'd0, 32'h40C);     // [A#14] x11 = 65535 (address relocated)
    u_imem.mem[46] = sw(5'd6, 5'd0, 32'h61C);       // [spill] spill A.x8 -> mem[0x61C]
    u_imem.mem[47] = sw(5'd11, 5'd0, 32'h620);      // [spill] spill A.x11 -> mem[0x620]
    u_imem.mem[48] = fmax_s(5'd14, 5'd1, 5'd9);     // [C#16] f14 = 4.0
    u_imem.mem[49] = addi(5'd6, 5'd0, 222);         // [B#8]
    u_imem.mem[50] = sw(5'd6, 5'd9, 0);             // [B#9] mem[0x10] = 222
    u_imem.mem[51] = fclass_s(5'd6, 5'd1);          // [C#17] x10 = 0x40 (+normal)
    u_imem.mem[52] = sw(5'd6, 5'd0, 32'h624);       // [spill] spill C.x10 -> mem[0x624]
    u_imem.mem[53] = feq_s(5'd6, 5'd1, 5'd1);       // [C#18] x11 = 1
    u_imem.mem[54] = sw(5'd6, 5'd0, 32'h628);       // [spill] spill C.x11 -> mem[0x628]
    u_imem.mem[55] = addi(5'd6, 5'd0, 333);         // [B#10]
    u_imem.mem[56] = sw(5'd6, 5'd10, 0);            // [B#11] mem[0x14] = 333 (unused, just a filler write)
    u_imem.mem[57] = lh(5'd6, 5'd0, 32'h40C);       // [A#15] x12 = -1 (address relocated)
    u_imem.mem[58] = sw(5'd6, 5'd0, 32'h62C);       // [spill] spill A.x12 -> mem[0x62C]
    u_imem.mem[59] = addi(5'd6, 5'd0, -17);         // [A#16] x13 = 0xFFFFFFEF (-17)
    u_imem.mem[60] = addi(5'd10, 5'd0, 5);          // [A#17] x14 = 5
    u_imem.mem[61] = mul(5'd11, 5'd6, 5'd10);       // [A#18] x15 = -85
    u_imem.mem[62] = div(5'd12, 5'd6, 5'd10);       // [A#19] x16 = -3  (load-use-free but immediate reuse of x13/x14 forwards)
    u_imem.mem[63] = rem(5'd13, 5'd6, 5'd10);       // [A#20] x17 = -2
    u_imem.mem[64] = divu(5'd14, 5'd6, 5'd10);      // [A#21] x18 = 858993455 (0x3333332F)
    u_imem.mem[65] = remu(5'd15, 5'd6, 5'd10);      // [A#22] x19 = 4
    u_imem.mem[66] = sw(5'd11, 5'd0, 32'h630);      // [spill] spill A.x15 -> mem[0x630]
    u_imem.mem[67] = sw(5'd12, 5'd0, 32'h634);      // [spill] spill A.x16 -> mem[0x634]
    u_imem.mem[68] = sw(5'd13, 5'd0, 32'h638);      // [spill] spill A.x17 -> mem[0x638]
    u_imem.mem[69] = sw(5'd14, 5'd0, 32'h63C);      // [spill] spill A.x18 -> mem[0x63C]
    u_imem.mem[70] = sw(5'd15, 5'd0, 32'h640);      // [spill] spill A.x19 -> mem[0x640]
    u_imem.mem[71] = flt_s(5'd11, 5'd9, 5'd1);      // [C#19] x12 = 1
    u_imem.mem[72] = sw(5'd11, 5'd0, 32'h644);      // [spill] spill C.x12 -> mem[0x644]
    u_imem.mem[73] = fle_s(5'd11, 5'd1, 5'd1);      // [C#20] x13 = 1
    u_imem.mem[74] = sw(5'd11, 5'd0, 32'h648);      // [spill] spill C.x13 -> mem[0x648]
    u_imem.mem[75] = fcvt_w_s(5'd11, 5'd3);         // [C#21] x14 = 7
    u_imem.mem[76] = sw(5'd11, 5'd0, 32'h64C);      // [spill] spill C.x14 -> mem[0x64C]
    u_imem.mem[77] = fmv_x_w(5'd11, 5'd1);          // [C#22] x15 = 0x40800000
    u_imem.mem[78] = sw(5'd11, 5'd0, 32'h650);      // [spill] spill C.x15 -> mem[0x650]
    u_imem.mem[79] = addi(5'd11, 5'd0, 50);         // [B#12]
    u_imem.mem[80] = sw(5'd11, 5'd4, 0);            // [B#13] mem[0x4] = 50
    u_imem.mem[81] = mulh(5'd11, 5'd6, 5'd10);      // [A#23] x20 = -1 (0xFFFFFFFF)
    u_imem.mem[82] = sw(5'd11, 5'd0, 32'h654);      // [spill] spill A.x20 -> mem[0x654]
    u_imem.mem[83] = mulhu(5'd11, 5'd6, 5'd10);     // [A#24] x21 = 4
    u_imem.mem[84] = sw(5'd11, 5'd0, 32'h658);      // [spill] spill A.x21 -> mem[0x658]
    u_imem.mem[85] = addi(5'd11, 5'd0, 999);        // [B#14]
    u_imem.mem[86] = sw(5'd11, 5'd3, 0);            // [B#15] mem[0x0] = 999
    u_imem.mem[87] = lr_w(5'd12, 5'd3);             // [B#16] x12 = 999, reserve addr A
    u_imem.mem[88] = addi(5'd13, 5'd0, 777);        // [B#17]
    u_imem.mem[89] = sc_w(5'd14, 5'd3, 5'd13);      // [B#18] reservation matches -> x14=0, mem[0x0]=777
    u_imem.mem[90] = lw(5'd15, 5'd3, 0);            // [B#19] x15 = 777 (confirms the store committed)
    u_imem.mem[91] = sw(5'd11, 5'd0, 32'h65C);      // [spill] spill B.x11 -> mem[0x65C]
    u_imem.mem[92] = sw(5'd12, 5'd0, 32'h660);      // [spill] spill B.x12 -> mem[0x660]
    u_imem.mem[93] = sw(5'd13, 5'd0, 32'h664);      // [spill] spill B.x13 -> mem[0x664]
    u_imem.mem[94] = sw(5'd14, 5'd0, 32'h668);      // [spill] spill B.x14 -> mem[0x668]
    u_imem.mem[95] = sw(5'd15, 5'd0, 32'h66C);      // [spill] spill B.x15 -> mem[0x66C]
    u_imem.mem[96] = mulhsu(5'd11, 5'd6, 5'd10);    // [A#25] x22 = -1 (0xFFFFFFFF)
    u_imem.mem[97] = sw(5'd10, 5'd0, 32'h670);      // [spill] spill A.x14 -> mem[0x670]
    u_imem.mem[98] = sw(5'd11, 5'd0, 32'h674);      // [spill] spill A.x22 -> mem[0x674]
    u_imem.mem[99] = lr_w(5'd10, 5'd3);             // [B#20] x16 = 777, reserve addr A again
    u_imem.mem[100] = addi(5'd11, 5'd0, 55);        // [B#21]
    u_imem.mem[101] = sw(5'd11, 5'd4, 0);           // [B#22] unrelated store to addr B invalidates the reservation
    u_imem.mem[102] = addi(5'd12, 5'd0, 888);       // [B#23]
    u_imem.mem[103] = sc_w(5'd13, 5'd3, 5'd12);     // [B#24] fails (reservation gone) -> x19=1, no store
    u_imem.mem[104] = lw(5'd12, 5'd3, 0);           // [B#25] x20 = 777 (unchanged)
    u_imem.mem[105] = sw(5'd4, 5'd0, 32'h678);      // [spill] spill B.x2 -> mem[0x678]
    u_imem.mem[106] = sw(5'd10, 5'd0, 32'h67C);     // [spill] spill B.x16 -> mem[0x67C]
    u_imem.mem[107] = sw(5'd11, 5'd0, 32'h680);     // [spill] spill B.x17 -> mem[0x680]
    u_imem.mem[108] = sw(5'd13, 5'd0, 32'h684);     // [spill] spill B.x19 -> mem[0x684]
    u_imem.mem[109] = sw(5'd12, 5'd0, 32'h688);     // [spill] spill B.x20 -> mem[0x688]
    u_imem.mem[110] = addi(5'd4, 5'd0, 7);          // [C#23]
    u_imem.mem[111] = fmv_w_x(5'd15, 5'd4);         // [C#24] f15 = 0x00000007 (raw)
    u_imem.mem[112] = lr_w(5'd4, 5'd3);             // [B#26] x21 = 777, reserve addr A
    u_imem.mem[113] = addi(5'd10, 5'd0, 444);       // [B#27]
    u_imem.mem[114] = sc_w(5'd11, 5'd7, 5'd10);     // [B#28] targets addr C, not the reserved addr A -> x23=1
    u_imem.mem[115] = lw(5'd10, 5'd3, 0);           // [B#29] x24 = 777 (addr A untouched)
    u_imem.mem[116] = sw(5'd3, 5'd0, 32'h68C);      // [spill] spill B.x1 -> mem[0x68C]
    u_imem.mem[117] = sw(5'd7, 5'd0, 32'h690);      // [spill] spill B.x3 -> mem[0x690]
    u_imem.mem[118] = sw(5'd4, 5'd0, 32'h694);      // [spill] spill B.x21 -> mem[0x694]
    u_imem.mem[119] = sw(5'd11, 5'd0, 32'h698);     // [spill] spill B.x23 -> mem[0x698]
    u_imem.mem[120] = sw(5'd10, 5'd0, 32'h69C);     // [spill] spill B.x24 -> mem[0x69C]
    u_imem.mem[121] = addi(5'd3, 5'd0, 555);        // [B#30]
    u_imem.mem[122] = amoswap_w(5'd4, 5'd8, 5'd3);  // [B#31] x26 = 111 (old), mem[0xC] = 555
    u_imem.mem[123] = lw(5'd7, 5'd8, 0);            // [B#32] x27 = 555
    u_imem.mem[124] = sw(5'd8, 5'd0, 32'h6A0);      // [spill] spill B.x4 -> mem[0x6A0]
    u_imem.mem[125] = sw(5'd3, 5'd0, 32'h6A4);      // [spill] spill B.x25 -> mem[0x6A4]
    u_imem.mem[126] = sw(5'd4, 5'd0, 32'h6A8);      // [spill] spill B.x26 -> mem[0x6A8]
    u_imem.mem[127] = sw(5'd7, 5'd0, 32'h6AC);      // [spill] spill B.x27 -> mem[0x6AC]
    u_imem.mem[128] = addi(5'd3, 5'd0, 0);          // [A#26] x23 = 0
    u_imem.mem[129] = div(5'd4, 5'd6, 5'd3);        // [A#27] x24 = -1  (div by zero)
    u_imem.mem[130] = rem(5'd7, 5'd6, 5'd3);        // [A#28] x25 = -17 (rem by zero returns dividend)
    u_imem.mem[131] = sw(5'd6, 5'd0, 32'h6B0);      // [spill] spill A.x13 -> mem[0x6B0]
    u_imem.mem[132] = sw(5'd3, 5'd0, 32'h6B4);      // [spill] spill A.x23 -> mem[0x6B4]
    u_imem.mem[133] = sw(5'd4, 5'd0, 32'h6B8);      // [spill] spill A.x24 -> mem[0x6B8]
    u_imem.mem[134] = sw(5'd7, 5'd0, 32'h6BC);      // [spill] spill A.x25 -> mem[0x6BC]
    u_imem.mem[135] = fsw(5'd3, 5'd5, 0);           // [C#25] mem[0] = 7.0 bits
    u_imem.mem[136] = flw(5'd16, 5'd5, 0);          // [C#26] f16 = 7.0
    u_imem.mem[137] = beq(5'd0, 5'd0, 8);           // [A#29] always taken, skip word30
    u_imem.mem[138] = addi(5'd3, 5'd0, 999);        // [A#30] skipped
    u_imem.mem[139] = addi(5'd3, 5'd0, 111);        // [A#31] x26 = 111
    u_imem.mem[140] = sw(5'd3, 5'd0, 32'h6C0);      // [spill] spill A.x26 -> mem[0x6C0]
    u_imem.mem[141] = bne(5'd1, 5'd2, 8);           // [A#32] 100 != 150 -> taken, skip word33
    u_imem.mem[142] = addi(5'd3, 5'd0, 888);        // [A#33] skipped
    u_imem.mem[143] = addi(5'd3, 5'd0, 222);        // [A#34] x27 = 222
    u_imem.mem[144] = sw(5'd1, 5'd0, 32'h6C4);      // [spill] spill A.x1 -> mem[0x6C4]
    u_imem.mem[145] = sw(5'd2, 5'd0, 32'h6C8);      // [spill] spill A.x2 -> mem[0x6C8]
    u_imem.mem[146] = sw(5'd3, 5'd0, 32'h6CC);      // [spill] spill A.x27 -> mem[0x6CC]
    u_imem.mem[147] = jal(5'd1, 8);                 // [A#35] x29 = 144, jump to word37
    u_imem.mem[148] = addi(5'd2, 5'd0, 666);        // [A#36] never executed
    u_imem.mem[149] = addi(5'd2, 5'd0, 444);        // [A#37] x30 = 444
    u_imem.mem[150] = sw(5'd1, 5'd0, 32'h6D0);      // [spill] spill A.x29 -> mem[0x6D0]
    u_imem.mem[151] = sw(5'd2, 5'd0, 32'h6D4);      // [spill] spill A.x30 -> mem[0x6D4]
    u_imem.mem[152] = addi(5'd1, 5'd0, 10);         // [B#33]
    u_imem.mem[153] = amoadd_w(5'd2, 5'd9, 5'd1);   // [B#34] x29 = 222 (old), mem[0x10] = 232
    u_imem.mem[154] = addi(5'd3, 5'd2, 1);          // [B#35] x30 = 223 (immediately uses AMO's rd)
    u_imem.mem[155] = sw(5'd1, 5'd0, 32'h6D8);      // [spill] spill B.x28 -> mem[0x6D8]
    u_imem.mem[156] = sw(5'd2, 5'd0, 32'h6DC);      // [spill] spill B.x29 -> mem[0x6DC]
    u_imem.mem[157] = sw(5'd3, 5'd0, 32'h6E0);      // [spill] spill B.x30 -> mem[0x6E0]
    u_imem.mem[158] = lw(5'd1, 5'd9, 0);            // [B#36] x31 = 232 (confirms the add committed)
    u_imem.mem[159] = sw(5'd9, 5'd0, 32'h6E4);      // [spill] spill B.x5 -> mem[0x6E4]
    u_imem.mem[160] = sw(5'd1, 5'd0, 32'h6E8);      // [spill] spill B.x31 -> mem[0x6E8]
    u_imem.mem[161] = auipc(5'd1, 1);               // [A#38] x28 = pc(152)+0x1000 = 0x1098
    u_imem.mem[162] = sw(5'd1, 5'd0, 32'h6EC);      // [spill] spill A.x28 -> mem[0x6EC]
    u_imem.mem[163] = flw(5'd17, 5'd5, 0);          // [C#27] f17 = 7.0 (load-use setup)
    u_imem.mem[164] = fadd_s(5'd18, 5'd17, 5'd1);   // [C#28] f18 = 7.0+4.0=11.0 (FLW->FADD hazard)
    u_imem.mem[165] = fadd_s(5'd19, 5'd1, 5'd2);    // [C#29] f19 = 7.0
    u_imem.mem[166] = fsub_s(5'd20, 5'd19, 5'd2);   // [C#30] f20 = 7.0-3.0=4.0 (EX/MEM FP forward)
    u_imem.mem[167] = lui(5'd1, 32'h12345);         // [A#39] x31 = 0x12345000
    u_imem.mem[168] = sw(5'd1, 5'd0, 32'h6F0);      // [spill] spill A.x31 -> mem[0x6F0]
    u_imem.mem[169] = jal(5'd0, 0);                 // halt (infinite self-loop)

    snapshot_imem();                                   // golden copy of the program
    for (int i = 0; i < 1024; i++) begin u_dmem.mem[i] = 32'h0; dmem_shadow[i] = 32'h0; end

    // ======================= RUN =======================
    reset = 1;
    repeat (2) @(posedge clk);
    reset = 0;
    mon_en = 1;                                        // memory monitors on
    // 170 words + 8 multi-cycle ops (~34 cycles each) + stalls, plus margin
    repeat (800) @(posedge clk);
    mon_en = 0;                                        // memory monitors off

    // ======================= RESULT CHECKS (80) =======================
    check_reg(0, 32'h0, "x0 stays zero");
    // ---- integer results of programs A, B, C (read back from their spill words) ----
    check_mem(32'h600, 32'h0000_00FA, "A x3");
    check_mem(32'h604, 32'h0000_0096, "A x4");
    check_mem(32'h608, 32'h0000_00FA, "A x5");
    check_mem(32'h60C, 32'h0000_00FB, "A x6");
    check_mem(32'h610, 32'h0000_0064, "A x7");
    check_mem(32'h614, 32'h0000_00FF, "A x9");
    check_mem(32'h618, 32'hFFFF_FFFF, "A x10");
    check_mem(32'h61C, 32'hFFFF_FFFF, "A x8");
    check_mem(32'h620, 32'h0000_FFFF, "A x11");
    check_mem(32'h624, 32'h0000_0040, "C x10 = FCLASS(+normal)");
    check_mem(32'h628, 32'h0000_0001, "C x11 = FEQ");
    check_mem(32'h62C, 32'hFFFF_FFFF, "A x12");
    check_mem(32'h630, 32'hFFFF_FFAB, "A x15 (MUL -17*5=-85)");
    check_mem(32'h634, 32'hFFFF_FFFD, "A x16 (DIV -17/5=-3)");
    check_mem(32'h638, 32'hFFFF_FFFE, "A x17 (REM -17%5=-2)");
    check_mem(32'h63C, 32'h3333_332F, "A x18 (DIVU)");
    check_mem(32'h640, 32'h0000_0004, "A x19 (REMU)");
    check_mem(32'h644, 32'h0000_0001, "C x12 = FLT");
    check_mem(32'h648, 32'h0000_0001, "C x13 = FLE");
    check_mem(32'h64C, 32'h0000_0007, "C x14 = FCVT.W.S(7.0)");
    check_mem(32'h650, 32'h4080_0000, "C x15 = FMV.X.W");
    check_mem(32'h654, 32'hFFFF_FFFF, "A x20 (MULH)");
    check_mem(32'h658, 32'h0000_0004, "A x21 (MULHU)");
    check_mem(32'h65C, 32'h0000_03E7, "B x11");
    check_mem(32'h660, 32'h0000_03E7, "B x12 (LR loaded value)");
    check_mem(32'h664, 32'h0000_0309, "B x13");
    check_mem(32'h668, 32'h0000_0000, "B x14 (SC success code)");
    check_mem(32'h66C, 32'h0000_0309, "B x15 (SC store confirmed via LW)");
    check_mem(32'h670, 32'h0000_0005, "A x14");
    check_mem(32'h674, 32'hFFFF_FFFF, "A x22 (MULHSU)");
    check_mem(32'h678, 32'h0000_0444, "B x2 (addr B, relocated +0x440)");
    check_mem(32'h67C, 32'h0000_0309, "B x16 (LR reloaded)");
    check_mem(32'h680, 32'h0000_0037, "B x17");
    check_mem(32'h684, 32'h0000_0001, "B x19 (SC fails after unrelated store)");
    check_mem(32'h688, 32'h0000_0309, "B x20 (unchanged: failed SC did not write)");
    check_mem(32'h68C, 32'h0000_0440, "B x1 (addr A, relocated +0x440)");
    check_mem(32'h690, 32'h0000_0448, "B x3 (addr C, relocated +0x440)");
    check_mem(32'h694, 32'h0000_0309, "B x21 (LR again)");
    check_mem(32'h698, 32'h0000_0001, "B x23 (SC fails on address mismatch)");
    check_mem(32'h69C, 32'h0000_0309, "B x24 (unchanged: mismatched SC did not write addr A)");
    check_mem(32'h6A0, 32'h0000_044C, "B x4 (addr D, relocated +0x440)");
    check_mem(32'h6A4, 32'h0000_022B, "B x25");
    check_mem(32'h6A8, 32'h0000_006F, "B x26 (AMOSWAP returns OLD value)");
    check_mem(32'h6AC, 32'h0000_022B, "B x27 (AMOSWAP new value committed)");
    check_mem(32'h6B0, 32'hFFFF_FFEF, "A x13 (-17)");
    check_mem(32'h6B4, 32'h0000_0000, "A x23");
    check_mem(32'h6B8, 32'hFFFF_FFFF, "A x24 (DIV by zero)");
    check_mem(32'h6BC, 32'hFFFF_FFEF, "A x25 (REM by zero returns dividend)");
    check_mem(32'h6C0, 32'h0000_006F, "A x26");
    check_mem(32'h6C4, 32'h0000_0064, "A x1");
    check_mem(32'h6C8, 32'h0000_0096, "A x2");
    check_mem(32'h6CC, 32'h0000_00DE, "A x27");
    check_mem(32'h6D0, 32'h0000_0250, "A x29 (JAL link = 4*word+4, position dependent)");
    check_mem(32'h6D4, 32'h0000_01BC, "A x30 (JAL landing)");
    check_mem(32'h6D8, 32'h0000_000A, "B x28");
    check_mem(32'h6DC, 32'h0000_00DE, "B x29 (AMOADD returns OLD value)");
    check_mem(32'h6E0, 32'h0000_00DF, "B x30 (dependent instr correctly forwarded AMO result)");
    check_mem(32'h6E4, 32'h0000_0450, "B x5 (addr E, relocated +0x440)");
    check_mem(32'h6E8, 32'h0000_00E8, "B x31 (AMOADD new value committed = 222+10)");
    check_mem(32'h6EC, 32'h0000_1284, "A x28 (AUIPC = 4*word+0x1000, position dependent)");
    check_mem(32'h6F0, 32'h1234_5000, "A x31 (LUI)");

    // ---- floating-point registers (program C) ----
    check_fp(1, 32'h4080_0000, "C f1 = 4.0");
    check_fp(2, 32'h4040_0000, "C f2 = 3.0");
    check_fp(3, 32'h40E0_0000, "C f3 = 7.0");
    check_fp(4, 32'h3F80_0000, "C f4 = 1.0");
    check_fp(5, 32'h4140_0000, "C f5 = 12.0");
    check_fp(6, 32'h3FAA_AAAB, "C f6 = 4/3");
    check_fp(7, 32'h4000_0000, "C f7 = sqrt(4)=2.0");
    check_fp(9, 32'hC000_0000, "C f9 = -2.0");
    check_fp(10, 32'hC080_0000, "C f10 = FSGNJ -> -4.0");
    check_fp(11, 32'h4080_0000, "C f11 = FSGNJN -> 4.0");
    check_fp(12, 32'hC080_0000, "C f12 = FSGNJX -> -4.0");
    check_fp(13, 32'hC000_0000, "C f13 = FMIN -> -2.0");
    check_fp(14, 32'h4080_0000, "C f14 = FMAX -> 4.0");
    check_fp(15, 32'h0000_0007, "C f15 = FMV.W.X (raw)");
    check_fp(16, 32'h40E0_0000, "C f16 = FLW");
    check_fp(17, 32'h40E0_0000, "C f17 = FLW (load-use setup)");
    check_fp(18, 32'h4130_0000, "C f18 = FADD after FLW (load-use hazard)");
    check_fp(19, 32'h40E0_0000, "C f19 = FADD");
    check_fp(20, 32'h4080_0000, "C f20 = FSUB after FADD (EX/MEM forward)");

    // ======================= INSTRUCTION MEMORY CHECKS =======================
    check_imem(0, addi(5'd1, 5'd0, 100), "word 0: first word");
    check_imem(147, jal(5'd1, 8), "word 147: jal x29 (JAL link test)");
    check_imem(161, auipc(5'd1, 1), "word 161: auipc x28");
    check_imem(87, lr_w(5'd12, 5'd3), "word 87: lr_w (LR/SC test 1)");
    check_imem(153, amoadd_w(5'd2, 5'd9, 5'd1), "word 153: amoadd_w");
    check_imem(31, fdiv_s(5'd6, 5'd1, 5'd2), "word 31: fdiv_s");
    check_imem(111, fmv_w_x(5'd15, 5'd4), "word 111: fmv_w_x");
    check_imem(169, jal(5'd0, 0), "word 169: halt loop");
    check_imem_intact();

    // ======================= DATA MEMORY CHECKS =======================
    // program A: word store, then byte (SB) and halfword (SH) stores into separate words
    check_dmem(32'h400, 32'h0000_00FA, "A mem[0x400] = SW of x3 (250)");
    check_dmem_bytes(32'h408, 32'h0000_FF64, 4'b0011, "A SB wrote bytes 0 and 1 (0x64, 0xFF)");
    check_dmem_bytes(32'h408, 32'h0000_0000, 4'b1100, "A SB left bytes 2 and 3 at zero");
    check_dmem_bytes(32'h40C, 32'h0000_FFFF, 4'b0011, "A SH wrote the lower halfword (0xFFFF)");
    check_dmem_bytes(32'h40C, 32'h0000_0000, 4'b1100, "A SH left the upper halfword at zero");
    // program B: LR/SC and AMO words
    check_dmem(32'h440, 32'h0000_0309, "B addr A: SC success stored 777");
    check_dmem(32'h444, 32'h0000_0037, "B addr B: unrelated store (55)");
    check_dmem(32'h448, 32'h0000_0000, "B addr C: failed SC left it untouched (0)");
    check_dmem(32'h44C, 32'h0000_022B, "B addr D: AMOSWAP committed (555)");
    check_dmem(32'h450, 32'h0000_00E8, "B addr E: AMOADD committed (222+10)");
    check_dmem(32'h454, 32'h0000_014D, "B spare word (333)");
    // program C: FSW
    check_dmem(32'h480, 32'h40E0_0000, "C FSW stored 7.0");
    check_dmem_shadow();
    $display("imem fetches = %0d, dmem write cycles = %0d", imem_fetches, dmem_writes);

    if (errors == 0) $display("RV32I_CORE_COMBINED TB PASS: %0d checks, 0 errors", checks);
    else begin
      $display("RV32I_CORE_COMBINED TB FAIL: %0d checks, %0d errors", checks, errors);
      $fatal(1);
    end
    $finish;
  end

  // Safety net so a hang shows a clear timeout instead of an infinite run.
  initial begin
    #200000;
    $display("RV32I_CORE_COMBINED TB TIMEOUT");
    $fatal(1);
  end

endmodule : tb_rv32i_core_combined