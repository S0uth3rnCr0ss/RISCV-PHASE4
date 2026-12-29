// Directed hazard tests for rv32i_core (Phase 4 design) -- PORTABLE version:
// no testbench writes into the register files (registers are zeroed by a program preamble).
// Every test: reset, load a tiny program, run, then check (1) the final register/memory
// values and (2) HOW MANY stall/flush cycles the hazard logic produced.
//
//   n_lu    = cycles where stall_if is high          (load-use stalls, int + FP)
//   n_flush = cycles where flush_if_id is high       (taken branch / jump)
//   n_exs   = cycles where ex_stall is high          (divide / FDIV / FSQRT)
//   n_mems  = cycles where mem_stall is high         (atomic read-modify-write)
//
// Compile with all rtl/core files + rtl/common/rv32_pkg.sv + tb/common/rv_asm_pkg.sv
// + tb/common/sram_model.sv. Top module: tb_hazards_portable.
module tb_hazards_portable;
  import rv32_pkg::*;
  import rv_asm_pkg::*;

  logic clk = 0;
  logic reset = 1;

  logic [31:0] imem_addr, imem_rdata;
  logic [31:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic [3:0]  dmem_byte_en;
  logic        dmem_we;
  
  // Memory transaction tracking
  int write_count [0:1023];

  logic [31:0] last_write_data [0:1023];
  logic [3:0]  last_write_be   [0:1023];

  int errors = 0;
  int checks = 0;
  int n_lu = 0, n_flush = 0, n_exs = 0, n_mems = 0;
  int slot = 0;                      // next free instruction slot while building a program
  int issue_fail = 0;                // known-issue test (reported separately)
  localparam int P = 11;             // preamble length: 7 integer + 4 FP register-zeroing instructions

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

  // ---- event counters: how often did each hazard mechanism fire? ----
  always @(posedge clk) begin
    if (!reset) begin
      if (dut.stall_if)    n_lu++;
      if (dut.flush_if_id) n_flush++;
      if (dut.ex_stall)    n_exs++;
      if (dut.mem_stall)   n_mems++;
    end
  end
  
  // ---- memory write monitor ----
    always @(posedge clk) begin
      if (!reset && dmem_we) begin
        if ((dmem_addr >> 2) < 1024) begin
          write_count[dmem_addr >> 2]++;
    
          last_write_data[dmem_addr >> 2] = dmem_wdata;
          last_write_be[dmem_addr >> 2]   = dmem_byte_en;
        end
      end
    end

  // ---- check helpers ----
  task automatic check_int(input int idx, input logic [31:0] exp, input string name);
    checks++;
    if (dut.u_regfile.regs[idx] !== exp) begin
      errors++;
      $display("  FAIL %s: x%0d=%h expected=%h", name, idx, dut.u_regfile.regs[idx], exp);
    end
  endtask

  task automatic check_fp(input int idx, input logic [31:0] exp, input string name);
    checks++;
    if (dut.u_fp_regfile.regs[idx] !== exp) begin
      errors++;
      $display("  FAIL %s: f%0d=%h expected=%h", name, idx, dut.u_fp_regfile.regs[idx], exp);
    end
  endtask

  task automatic check_mem(input int word, input logic [31:0] exp, input string name);
    checks++;
    if (u_dmem.mem[word] !== exp) begin
      errors++;
      $display("  FAIL %s: mem[%0d]=%h expected=%h", name, word, u_dmem.mem[word], exp);
    end
  endtask

  task automatic check_cnt(input string what, input int got, input int exp);
    checks++;
    if (got !== exp) begin
      errors++;
      $display("  FAIL %s: count=%0d expected=%0d", what, got, exp);
    end
  endtask

  task automatic check_range(input string what, input int got, input int lo, input int hi);
    checks++;
    $display("  info %s = %0d cycles (expected %0d..%0d)", what, got, lo, hi);
    if (got < lo || got > hi) begin
      errors++;
      $display("  FAIL %s: count=%0d outside %0d..%0d", what, got, lo, hi);
    end
  endtask
  
  // Check how many times a memory word was written
  task automatic check_write_count(
      input int word,
      input int expected,
      input string name
    );
      checks++;
    
      if (write_count[word] !== expected) begin
        errors++;
        $display("  FAIL %s: write_count[%0d]=%0d expected=%0d",
                 name, word, write_count[word], expected);
      end
    endtask
    
    
    // Check the most recent write data and byte-enable mask
    task automatic check_last_write(
      input int word,
      input logic [31:0] expected_data,
      input logic [3:0] expected_be,
      input string name
    );
      checks++;
    
      if ((last_write_data[word] !== expected_data) ||
          (last_write_be[word] !== expected_be)) begin
    
        errors++;
        $display("  FAIL %s: word=%0d data=%h (expected %h), BE=%b (expected %b)",
                 name, word,
                 last_write_data[word], expected_data,
                 last_write_be[word], expected_be);
      end
    endtask

  // ---- test framework ----
  task automatic begin_test(input string name);
    $display("TEST: %s", name);
    reset = 1;
    n_lu = 0; n_flush = 0; n_exs = 0; n_mems = 0;
    for (int i = 0; i < 1024; i++) begin
      u_imem.mem[i] = 32'h0000_0013;          // nop: code after the program just runs through
      u_dmem.mem[i] = 32'h0;
      
      
      // Reset memory transaction tracking
      write_count[i]     = 0;
      last_write_data[i] = 32'b0;
      last_write_be[i]   = 4'b0;
    end
    slot = 0;
    // The register files have no reset, so every test starts by zeroing the registers it uses
    // with real instructions (no testbench writes into the register files).
    for (int r = 1; r <= 7; r++) emit(addi(r[4:0], 5'd0, 0));
    for (int r = 1; r <= 4; r++) emit(fcvt_s_w(r[4:0], 5'd0));
  endtask

  task automatic emit(input logic [31:0] w);
    u_imem.mem[slot] = w;
    slot++;
  endtask

  task automatic go(input int cycles);
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (cycles + 16) @(posedge clk);   // +16: preamble
    @(negedge clk);
  endtask

  initial begin
    // =====================================================================
    // 1. FORWARDING (integer)
    // =====================================================================
    begin_test("forward from EX/MEM (producer 1 instruction ahead)");
    emit(addi(5'd1, 5'd0, 5));
    emit(addi(5'd2, 5'd1, 1));
    go(20);
    check_int(2, 32'd6, "EX/MEM forward");
    check_cnt("stalls", n_lu, 0);

    begin_test("forward from MEM/WB (producer 2 ahead)");
    emit(addi(5'd1, 5'd0, 5));
    emit(nop());
    emit(addi(5'd2, 5'd1, 1));
    go(20);
    check_int(2, 32'd6, "MEM/WB forward");

    begin_test("register-file bypass (producer 3 ahead)");
    emit(addi(5'd1, 5'd0, 5));
    emit(nop());
    emit(nop());
    emit(addi(5'd2, 5'd1, 1));
    go(20);
    check_int(2, 32'd6, "regfile write-first bypass");

    begin_test("priority: newest producer wins (EX/MEM over MEM/WB)");
    emit(addi(5'd1, 5'd0, 1));
    emit(addi(5'd1, 5'd0, 2));
    emit(addi(5'd2, 5'd1, 10));
    go(20);
    check_int(2, 32'd12, "newest x1 (=2) must be used");

    begin_test("x0 is never forwarded");
    emit(addi(5'd0, 5'd0, 5));      // writes to x0 are ignored
    emit(addi(5'd1, 5'd0, 1));
    go(20);
    check_int(1, 32'd1, "x0 reads as 0");

    begin_test("two operands forwarded from different stages");
    emit(addi(5'd1, 5'd0, 3));
    emit(addi(5'd2, 5'd0, 4));
    emit(add_(5'd3, 5'd1, 5'd2));
    emit(sub_(5'd4, 5'd2, 5'd1));
    go(25);
    check_int(3, 32'd7, "x1 (MEM/WB) + x2 (EX/MEM)");
    check_int(4, 32'd1, "sub with forwarded operands");

    begin_test("store data and address base forwarded, then load it back");
    emit(addi(5'd4, 5'd0, 256));
    emit(addi(5'd1, 5'd0, 85));
    emit(sw(5'd1, 5'd4, 0));
    emit(lw(5'd5, 5'd4, 0));
    go(25);
    check_mem(64, 32'd85, "sw stored forwarded value");
    check_int(5, 32'd85, "lw read it back");

    // =====================================================================
    // 2. LOAD-USE STALL
    // =====================================================================
    begin_test("load-use: consumer right behind a load -> exactly 1 stall");
    u_dmem.mem[64] = 32'd100;
    emit(addi(5'd4, 5'd0, 256));
    emit(lw(5'd5, 5'd4, 0));
    emit(addi(5'd6, 5'd5, 1));
    go(25);
    check_int(5, 32'd100, "loaded value");
    check_int(6, 32'd101, "consumer got loaded value");
    check_cnt("load-use stalls", n_lu, 1);

    begin_test("load, one independent instruction, then consumer -> no stall");
    u_dmem.mem[64] = 32'd100;
    emit(addi(5'd4, 5'd0, 256));
    emit(lw(5'd5, 5'd4, 0));
    emit(addi(5'd7, 5'd0, 1));
    emit(addi(5'd6, 5'd5, 1));
    go(25);
    check_int(6, 32'd101, "forward from MEM/WB after load");
    check_int(7, 32'd1, "independent instruction");
    check_cnt("load-use stalls", n_lu, 0);

    begin_test("load-use on the rs2 operand");
    u_dmem.mem[64] = 32'd100;
    emit(addi(5'd4, 5'd0, 256));
    emit(lw(5'd5, 5'd4, 0));
    emit(add_(5'd6, 5'd0, 5'd5));
    go(25);
    check_int(6, 32'd100, "rs2 load-use");
    check_cnt("load-use stalls", n_lu, 1);

    begin_test("load into x0 never causes a stall");
    u_dmem.mem[64] = 32'd100;
    emit(addi(5'd4, 5'd0, 256));
    emit(lw(5'd0, 5'd4, 0));
    emit(addi(5'd1, 5'd0, 1));
    go(25);
    check_int(1, 32'd1, "x0 still reads 0");
    check_cnt("load-use stalls", n_lu, 0);

    // =====================================================================
    // 3. CONTROL HAZARDS (branch / jump flush)
    // =====================================================================
    begin_test("taken branch squashes the 2 following instructions");
    emit(beq(5'd0, 5'd0, 12));
    emit(addi(5'd1, 5'd0, 1));      // must be squashed
    emit(addi(5'd2, 5'd0, 2));      // must be squashed
    emit(addi(5'd3, 5'd0, 3));      // branch target
    go(25);
    check_int(1, 32'd0, "squashed instr 1 left no trace");
    check_int(2, 32'd0, "squashed instr 2 left no trace");
    check_int(3, 32'd3, "branch target executed");
    check_cnt("branch flushes", n_flush, 1);

    begin_test("not-taken branch costs nothing");
    emit(bne(5'd0, 5'd0, 12));
    emit(addi(5'd1, 5'd0, 1));
    emit(addi(5'd2, 5'd0, 2));
    go(25);
    check_int(1, 32'd1, "fall-through 1");
    check_int(2, 32'd2, "fall-through 2");
    check_cnt("branch flushes", n_flush, 0);

    begin_test("jal: link address and flush");
    emit(jal(5'd5, 12));                         // jal sits at byte address 4*P
    emit(addi(5'd1, 5'd0, 1));
    emit(addi(5'd2, 5'd0, 2));
    emit(addi(5'd3, 5'd0, 3));
    go(25);
    check_int(5, 32'(4*(P+1)), "link = pc+4");
    check_int(1, 32'd0, "squashed 1");
    check_int(2, 32'd0, "squashed 2");
    check_int(3, 32'd3, "jal target");
    check_cnt("jal flushes", n_flush, 1);

    begin_test("jalr with base register forwarded from the instruction before it");
    emit(addi(5'd6, 5'd0, 4*(P+4)));            // target = slot P+4
    emit(jalr(5'd5, 5'd6, 0));
    emit(addi(5'd1, 5'd0, 1));
    emit(addi(5'd2, 5'd0, 2));
    emit(addi(5'd3, 5'd0, 3));      // jalr target
    go(25);
    check_int(5, 32'(4*(P+2)), "jalr link = pc+4");
    check_int(1, 32'd0, "squashed 1");
    check_int(2, 32'd0, "squashed 2");
    check_int(3, 32'd3, "jalr target");
    check_cnt("jalr flushes", n_flush, 1);

    begin_test("branch compares forwarded operands");
    emit(addi(5'd1, 5'd0, 5));
    emit(addi(5'd2, 5'd0, 5));
    emit(beq(5'd1, 5'd2, 12));
    emit(addi(5'd3, 5'd0, 1));
    emit(addi(5'd4, 5'd0, 1));
    emit(addi(5'd5, 5'd0, 9));
    go(30);
    check_int(3, 32'd0, "squashed 3");
    check_int(4, 32'd0, "squashed 4");
    check_int(5, 32'd9, "branch target");
    check_cnt("branch flushes", n_flush, 1);

    begin_test("load-use stall feeding a branch (stall + flush together)");
    u_dmem.mem[64] = 32'd100;
    emit(addi(5'd4, 5'd0, 256));
    emit(addi(5'd6, 5'd0, 100));
    emit(lw(5'd5, 5'd4, 0));
    emit(beq(5'd5, 5'd6, 12));
    emit(addi(5'd1, 5'd0, 1));
    emit(addi(5'd2, 5'd0, 2));
    emit(addi(5'd3, 5'd0, 3));
    go(35);
    check_int(1, 32'd0, "squashed 1");
    check_int(2, 32'd0, "squashed 2");
    check_int(3, 32'd3, "branch target");
    check_cnt("load-use stalls", n_lu, 1);
    check_cnt("branch flushes", n_flush, 1);

    // =====================================================================
    // 4. MULTI-CYCLE UNITS
    // =====================================================================
    begin_test("divide stalls the pipeline and the dependent instruction gets the result");
    emit(addi(5'd1, 5'd0, 20));
    emit(addi(5'd2, 5'd0, 4));
    emit(div(5'd3, 5'd1, 5'd2));
    emit(addi(5'd4, 5'd3, 1));
    go(80);
    check_int(3, 32'd5, "20/4");
    check_int(4, 32'd6, "dependent instruction");
    check_range("ex_stall during div", n_exs, 30, 36);

    begin_test("multiply does not stall, result forwarded");
    emit(addi(5'd1, 5'd0, 6));
    emit(addi(5'd2, 5'd0, 7));
    emit(mul(5'd3, 5'd1, 5'd2));
    emit(addi(5'd4, 5'd3, 1));
    go(30);
    check_int(3, 32'd42, "6*7");
    check_int(4, 32'd43, "forwarded mul result");
    check_cnt("ex_stall during mul", n_exs, 0);

    // =====================================================================
    // 5. ATOMICS
    // =====================================================================
    begin_test("atomic: 2-cycle read-modify-write, consumer gets the OLD value");
    u_dmem.mem[64] = 32'd10;
    emit(addi(5'd4, 5'd0, 256));
    emit(addi(5'd5, 5'd0, 5));
    emit(amoadd_w(5'd6, 5'd4, 5'd5));
    emit(addi(5'd7, 5'd6, 1));
    go(30);
    check_int(6, 32'd10, "amoadd returns old value");
    check_int(7, 32'd11, "consumer of the atomic's rd");
    check_mem(64, 32'd15, "memory updated once");
    check_cnt("mem_stall cycles", n_mems, 1);
    check_cnt("load-use stalls (atomic counts as a load)", n_lu, 1);
    
        // ADD:
    check_write_count(64, 1, "AMO must write exactly once");
    check_last_write(64, 32'd15, 4'b1111, "AMO write data");

    // =====================================================================
    // 6. FLOATING POINT HAZARDS
    // =====================================================================
    begin_test("FP forwarding: EX/MEM, MEM/WB and regfile bypass");
    u_dmem.mem[64] = 32'h3f80_0000;   // 1.0
    u_dmem.mem[65] = 32'h4000_0000;   // 2.0
    emit(addi(5'd4, 5'd0, 256));
    emit(flw(5'd1, 5'd4, 0));
    emit(flw(5'd2, 5'd4, 4));
    emit(nop());
    emit(fadd_s(5'd3, 5'd1, 5'd2));
    emit(fadd_s(5'd4, 5'd3, 5'd3));
    go(40);
    check_fp(3, 32'h4040_0000, "1.0+2.0");
    check_fp(4, 32'h40c0_0000, "3.0+3.0 (EX/MEM forward)");
    check_cnt("load-use stalls", n_lu, 0);

    begin_test("FLW load-use: 1 stall");
    u_dmem.mem[64] = 32'h4000_0000;   // 2.0
    emit(addi(5'd4, 5'd0, 256));
    emit(flw(5'd1, 5'd4, 0));
    emit(fadd_s(5'd2, 5'd1, 5'd1));
    go(30);
    check_fp(2, 32'h4080_0000, "2.0+2.0");
    check_cnt("FLW load-use stalls", n_lu, 1);

    begin_test("integer and FP register numbers must not be confused");
    u_dmem.mem[64] = 32'h4000_0000;   // 2.0
    emit(addi(5'd4, 5'd0, 256));
    emit(flw(5'd3, 5'd4, 0));         // f3 = 2.0
    emit(addi(5'd3, 5'd0, 9));        // x3 = 9  (same register NUMBER, other register file)
    emit(fadd_s(5'd4, 5'd3, 5'd3));   // must use f3, not x3
    go(30);
    check_int(3, 32'd9, "x3");
    check_fp(4, 32'h4080_0000, "f4 = f3+f3 = 4.0 (not built from x3)");

    begin_test("FDIV stalls, dependent FADD gets the quotient");
    u_dmem.mem[64] = 32'h3f80_0000;   // 1.0
    u_dmem.mem[65] = 32'h4000_0000;   // 2.0
    emit(addi(5'd4, 5'd0, 256));
    emit(flw(5'd1, 5'd4, 0));
    emit(flw(5'd2, 5'd4, 4));
    emit(nop());
    emit(fdiv_s(5'd3, 5'd1, 5'd2));
    emit(fadd_s(5'd4, 5'd3, 5'd3));
    go(120);
    check_fp(3, 32'h3f00_0000, "1.0/2.0");
    check_fp(4, 32'h3f80_0000, "0.5+0.5");
    check_range("ex_stall during fdiv", n_exs, 48, 56);

    // =====================================================================
    // 7. KNOWN-ISSUE CHECK (see the code walkthrough, section 5):
    //    an atomic directly followed by a divide. If this FAILS, the stall logic is
    //    re-running the atomic while the divide waits.
    // =====================================================================
    begin_test("KNOWN-ISSUE: amoadd directly followed by div");
    u_dmem.mem[64] = 32'd10;
    emit(addi(5'd4, 5'd0, 256));
    emit(addi(5'd5, 5'd0, 5));
    emit(addi(5'd1, 5'd0, 20));
    emit(addi(5'd2, 5'd0, 4));
    emit(amoadd_w(5'd6, 5'd4, 5'd5));
    emit(div(5'd3, 5'd1, 5'd2));
    go(100);

    // Memory transaction checks
    check_write_count(64, 1, "AMO followed by DIV must write once");
    check_last_write(64, 32'd15, 4'b1111, "AMO followed by DIV write data");
    
    if (u_dmem.mem[64] !== 32'd15 || 
        dut.u_regfile.regs[6] !== 32'd10 || 
        dut.u_regfile.regs[3] !== 32'd5) begin
            issue_fail = 1;
              $display("  KNOWN-ISSUE FAIL: mem[64]=%0d (expect 15), x6=%0d (expect 10), x3=%0d (expect 5)",
                       u_dmem.mem[64], dut.u_regfile.regs[6], dut.u_regfile.regs[3]);
              $display("  -> the atomic was executed more than once while the divide stalled the pipeline");
    end else begin
      $display("  KNOWN-ISSUE check passed: the atomic ran exactly once");
    end
    
     // =====================================================================
    // 8. ADDITIONAL TESTS (hazards not covered above)
    // =====================================================================

    // ---- 8a. LR/SC reservation ----
    begin_test("LR/SC: reservation holds, SC succeeds");
    u_dmem.mem[64] = 32'd999;
    emit(addi(5'd4, 5'd0, 256));
    emit(addi(5'd5, 5'd0, 777));
    emit(addi(5'd2, 5'd0, 55));          // x2 starts non-zero so the success code 0 is visible
    emit(lr_w(5'd1, 5'd4));              // x1 = 999, reserve 0x100
    emit(sc_w(5'd2, 5'd4, 5'd5));        // reservation valid -> x2 = 0, mem = 777
    emit(lw(5'd3, 5'd4, 0));             // reads the SC's store back
    go(40);
    check_int(1, 32'd999, "LR loaded value");
    check_int(2, 32'd0,   "SC success code");
    check_int(3, 32'd777, "LW sees the SC store");
    check_mem(64, 32'd777, "SC committed");
    
        // ADD:
    check_write_count(64, 1, "successful SC writes once");
    check_last_write(64, 32'd777, 4'b1111, "SC write data");

    begin_test("LR/SC: unrelated store in between breaks the reservation");
    u_dmem.mem[64] = 32'd999;
    emit(addi(5'd4, 5'd0, 256));
    emit(addi(5'd5, 5'd0, 888));
    emit(addi(5'd6, 5'd0, 260));         // a different word (0x104)
    emit(lr_w(5'd1, 5'd4));              // x1 = 999, reserve 0x100
    emit(sw(5'd5, 5'd6, 0));             // unrelated store to 0x104 invalidates the reservation
    emit(sc_w(5'd2, 5'd4, 5'd5));        // must FAIL: x2 = 1, no store
    emit(lw(5'd3, 5'd4, 0));
    go(40);
    check_int(1, 32'd999, "LR loaded value");
    check_int(2, 32'd1,   "SC failure code");
    check_int(3, 32'd999, "failed SC did not write");
    check_mem(64, 32'd999, "word 0x100 unchanged");
    check_mem(65, 32'd888, "unrelated store committed");
    
    // ADD:
    check_write_count(64, 0, "failed SC must not write reserved word");
    check_write_count(65, 1, "unrelated SW writes once");

    begin_test("LR/SC: SC to a different address fails");
    u_dmem.mem[64] = 32'd999;
    emit(addi(5'd4, 5'd0, 256));
    emit(addi(5'd6, 5'd0, 264));         // 0x108, not the reserved address
    emit(addi(5'd5, 5'd0, 444));
    emit(lr_w(5'd1, 5'd4));              // reserve 0x100
    emit(sc_w(5'd2, 5'd6, 5'd5));        // address mismatch -> x2 = 1, no store
    emit(lw(5'd3, 5'd4, 0));
    go(40);
    check_int(2, 32'd1,   "SC failure code (address mismatch)");
    check_int(3, 32'd999, "reserved word untouched");
    check_mem(66, 32'd0,  "mismatched target not written");
    check_mem(64, 32'd999, "word 0x100 unchanged");
    // ADD:
    check_write_count(66, 0, "failed SC must not write target");
    check_write_count(64, 0, "LR must not write memory");
    
    // ---- 8b. sub-word loads and stores ----
    begin_test("sub-word loads: sign and zero extension");
    u_dmem.mem[64] = 32'h89AB_CDEF;
    emit(addi(5'd4, 5'd0, 256));
    emit(lb (5'd1, 5'd4, 1));            // byte 1 = 0xCD -> sign-extended
    emit(lbu(5'd2, 5'd4, 3));            // byte 3 = 0x89 -> zero-extended
    emit(lh (5'd3, 5'd4, 0));            // half 0 = 0xCDEF -> sign-extended
    emit(lhu(5'd5, 5'd4, 2));            // half 1 = 0x89AB -> zero-extended
    go(30);
    check_int(1, 32'hFFFF_FFCD, "lb  byte 1");
    check_int(2, 32'h0000_0089, "lbu byte 3");
    check_int(3, 32'hFFFF_CDEF, "lh  half 0");
    check_int(5, 32'h0000_89AB, "lhu half 1");

    begin_test("sub-word stores: byte and halfword lanes, then load back");
    emit(addi(5'd4, 5'd0, 256));
    emit(addi(5'd6, 5'd0, 170));         // 0xAA
    emit(addi(5'd7, 5'd0, 1971));        // 0x07B3
    emit(sb(5'd6, 5'd4, 5));             // byte lane 1 of word 0x104
    emit(sh(5'd7, 5'd4, 10));            // upper halfword of word 0x108
    emit(lw(5'd1, 5'd4, 4));             // SB -> LW same word
    emit(lw(5'd2, 5'd4, 8));             // SH -> LW same word
    go(35);
    check_mem(65, 32'h0000_AA00, "SB wrote lane 1 only");
    check_mem(66, 32'h07B3_0000, "SH wrote the upper halfword only");
    check_int(1, 32'h0000_AA00, "LW after SB");
    check_int(2, 32'h07B3_0000, "LW after SH");
    // ADD:
    check_write_count(65, 1, "SB transaction count");
    check_write_count(66, 1, "SH transaction count");
    
    check_last_write(65, 32'hAAAA_AAAA, 4'b0010,
                 "SB byte lane 1");

    check_last_write(66, 32'h07B3_07B3, 4'b1100,
                     "SH upper halfword");

    // ---- 8c. FSQRT ----
    begin_test("FSQRT stalls, dependent FADD gets the root");
    u_dmem.mem[64] = 32'h4080_0000;      // 4.0
    emit(addi(5'd4, 5'd0, 256));
    emit(flw(5'd1, 5'd4, 0));
    emit(nop());
    emit(fsqrt_s(5'd2, 5'd1));
    emit(fadd_s(5'd3, 5'd2, 5'd2));
    go(120);
    check_fp(2, 32'h4000_0000, "sqrt(4.0) = 2.0");
    check_fp(3, 32'h4080_0000, "2.0 + 2.0");
    check_range("ex_stall during fsqrt", n_exs, 1, 200);   // tighten after the first run
    
    // ---- Memory Hazard 1: Store followed by Load ----
    begin_test("MEM RAW: load immediately after store to same address");
    
    emit(addi(5'd4, 5'd0, 256));  // x4 = base address
    emit(addi(5'd5, 5'd0, 111));  // x5 = 111
    
    emit(sw(5'd5, 5'd4, 0));      // MEM[256] = 111
    emit(lw(5'd6, 5'd4, 0));      // x6 = MEM[256]
    
    go(30);
    
    check_mem(64, 32'd111, "store committed");
    check_int(6, 32'd111, "load reads recently stored value");
    check_cnt("load-use stalls", n_lu, 0);
    
        // ADD:
    check_write_count(64, 1, "one SW transaction");
    check_last_write(64, 32'd111, 4'b1111, "SW data and byte enables");
    
    // ---- Memory Hazard 2: Load result used as Store data ----
    begin_test("MEM RAW: loaded data immediately used by store");
    
    u_dmem.mem[64] = 32'd123;
    
    emit(addi(5'd4, 5'd0, 256));  // x4 = base address
    emit(lw(5'd5, 5'd4, 0));     // x5 = MEM[256] = 123
    
    emit(sw(5'd5, 5'd4, 4));     // MEM[260] = x5
    emit(lw(5'd6, 5'd4, 4));     // Read stored value
    
    go(35);
    
    check_int(5, 32'd123, "loaded source value");
    check_mem(65, 32'd123, "store uses loaded data");
    check_int(6, 32'd123, "load reads stored value");
    check_cnt("load-use stalls", n_lu, 1);
    // ADD:
    check_write_count(64, 0, "LW must not write source word");
    check_write_count(65, 1, "SW writes destination word");
    check_last_write(65, 32'd123, 4'b1111, "forwarded store data");
        
    // ---- Memory Hazard 3: Two stores to the same address ----
    begin_test("MEM WAW: consecutive stores to same address");
    
    emit(addi(5'd4, 5'd0, 256));  // x4 = base address
    emit(addi(5'd5, 5'd0, 11));   // First value
    emit(addi(5'd6, 5'd0, 22));   // Second value
    
    emit(sw(5'd5, 5'd4, 0));     // MEM[256] = 11
    emit(sw(5'd6, 5'd4, 0));     // MEM[256] = 22
    
    emit(lw(5'd7, 5'd4, 0));     // Read final value
    
    go(35);
    
    check_mem(64, 32'd22, "latest store wins");
    check_int(7, 32'd22, "load reads latest stored value");
    check_cnt("load-use stalls", n_lu, 0);
    
    // ADD:
    check_write_count(64, 2, "two stores to same word");
    check_last_write(64, 32'd22, 4'b1111, "second store wins");

    // ---- 8d. taken branch directly behind an atomic ----
    begin_test("taken branch directly behind an AMO is not lost");
    u_dmem.mem[64] = 32'd10;
    emit(addi(5'd4, 5'd0, 256));
    emit(addi(5'd5, 5'd0, 5));
    emit(amoadd_w(5'd6, 5'd4, 5'd5));    // 2-cycle atomic, mem_stall freezes the front end
    emit(beq(5'd0, 5'd0, 12));           // taken branch right behind it
    emit(addi(5'd1, 5'd0, 1));           // must be squashed
    emit(addi(5'd2, 5'd0, 2));           // must be squashed
    emit(addi(5'd3, 5'd0, 3));           // branch target
    go(40);
    check_int(6, 32'd10, "amoadd returns old value");
    check_mem(64, 32'd15, "atomic ran once");
    check_int(1, 32'd0, "squashed 1");
    check_int(2, 32'd0, "squashed 2");
    check_int(3, 32'd3, "branch target reached");
    check_range("branch flush cycles", n_flush, 1, 2);     // may be 2 while the atomic holds EX
    
    

    // ---- 8e. SC directly followed by a multi-cycle FP op ----
    begin_test("SC.W directly followed by FDIV (SC must not repeat)");
    u_dmem.mem[64] = 32'd40;
    u_dmem.mem[65] = 32'h4080_0000;      // 4.0
    u_dmem.mem[66] = 32'h4000_0000;      // 2.0
    emit(addi(5'd4, 5'd0, 256));
    emit(addi(5'd5, 5'd0, 66));
    emit(flw(5'd1, 5'd4, 4));
    emit(flw(5'd2, 5'd4, 8));
    emit(nop());
    emit(addi(5'd2, 5'd0, 55));          // x2 starts non-zero
    emit(lr_w(5'd7, 5'd4));              // x7 = 40, reserve 0x100
    emit(sc_w(5'd2, 5'd4, 5'd5));        // success: x2 = 0, mem = 66
    emit(fdiv_s(5'd3, 5'd1, 5'd2));      // multi-cycle op right behind the SC (f2 = 2.0)
    go(120);
    check_int(7, 32'd40, "LR loaded value");
    check_int(2, 32'd0,  "SC success code stays 0 (a replayed SC would return 1)");
    check_mem(64, 32'd66, "SC committed");
    check_fp(3, 32'h4000_0000, "4.0 / 2.0");

    // ---- 8f. write-after-read ----
    begin_test("WAR: a later write must not change what the earlier reader saw");
    emit(addi(5'd1, 5'd0, 3));
    emit(add_(5'd2, 5'd1, 5'd1));        // reads x1 = 3
    emit(addi(5'd1, 5'd0, 99));          // later write to x1
    go(25);
    check_int(2, 32'd6,  "reader used the old x1");
    check_int(1, 32'd99, "later write landed");
    
    // =====================================================================
    // 9. PIPELINE STRESS TESTS
    // =====================================================================
    
    // -------------------------------------------------------------
    // 9.1 BACK-TO-BACK ALU OPERATIONS
    // ADD -> SUB -> XOR -> AND -> OR
    // -------------------------------------------------------------
    begin_test("STRESS: back-to-back ALU forwarding");
    
    emit(addi(5'd1, 5'd0, 15));       // x1 = 15
    emit(addi(5'd2, 5'd0, 51));       // x2 = 51
    
    emit(add_(5'd3, 5'd1, 5'd2));     // x3 = 66
    emit(sub_(5'd4, 5'd3, 5'd1));     // x4 = 51
    emit(xor_(5'd5, 5'd4, 5'd2));     // x5 = 0
    emit(and_(5'd6, 5'd5, 5'd1));     // x6 = 0
    emit(or_(5'd7, 5'd6, 5'd1));      // x7 = 15
    
    go(35);
    
    check_int(3, 32'd66, "ADD result");
    check_int(4, 32'd51, "SUB result");
    check_int(5, 32'd0,  "XOR result");
    check_int(6, 32'd0,  "AND result");
    check_int(7, 32'd15, "OR result");
    check_cnt("ALU load-use stalls", n_lu, 0);
    
    
    // -------------------------------------------------------------
    // 9.2 FORWARDING PRIORITY
    // Multiple writes to same destination
    // -------------------------------------------------------------
    begin_test("STRESS: repeated writes to same destination");
    
    emit(addi(5'd1, 5'd0, 10));
    emit(addi(5'd1, 5'd0, 20));
    emit(addi(5'd1, 5'd0, 30));
    emit(addi(5'd1, 5'd0, 40));
    
    emit(addi(5'd2, 5'd1, 5));        // must use newest x1 = 40
    
    go(30);
    
    check_int(1, 32'd40, "latest x1 value");
    check_int(2, 32'd45, "consumer uses newest producer");
    
    
    // -------------------------------------------------------------
    // 9.3 LOAD-USE CHAIN
    // LW -> ADD -> SW -> LW
    // -------------------------------------------------------------
    begin_test("STRESS: load-use dependency chain");
    
    u_dmem.mem[64] = 32'd100;
    
    emit(addi(5'd4, 5'd0, 256));
    emit(lw(5'd5, 5'd4, 0));          // x5 = 100
    emit(addi(5'd6, 5'd5, 25));       // x6 = 125
    emit(sw(5'd6, 5'd4, 4));          // mem[65] = 125
    emit(lw(5'd7, 5'd4, 4));          // x7 = 125
    
    go(40);
    
    check_int(5, 32'd100, "loaded source");
    check_int(6, 32'd125, "ADD uses loaded data");
    check_int(7, 32'd125, "final load");
    check_mem(65, 32'd125, "stored result");
    check_cnt("load-use stalls", n_lu, 1);
    check_write_count(65, 1, "one store transaction");
    
    
    // -------------------------------------------------------------
    // 9.4 STORE-LOAD SEQUENCE
    // SW -> LW -> SW -> LW
    // -------------------------------------------------------------
    begin_test("STRESS: consecutive store-load transactions");
    
    emit(addi(5'd4, 5'd0, 256));
    emit(addi(5'd5, 5'd0, 111));
    
    emit(sw(5'd5, 5'd4, 0));          // mem[64] = 111
    emit(lw(5'd6, 5'd4, 0));          // x6 = 111
    emit(sw(5'd6, 5'd4, 4));          // mem[65] = 111
    emit(lw(5'd7, 5'd4, 4));          // x7 = 111
    
    go(40);
    
    check_int(6, 32'd111, "first load");
    check_int(7, 32'd111, "second load");
    check_mem(64, 32'd111, "first store");
    check_mem(65, 32'd111, "second store");
    
    check_write_count(64, 1, "first store count");
    check_write_count(65, 1, "second store count");
    
    
    // -------------------------------------------------------------
    // 9.5 BRANCH-HEAVY SEQUENCE
    // Taken and not-taken branches mixed with ALU
    // -------------------------------------------------------------
    begin_test("STRESS: mixed taken and not-taken branches");
    
    emit(addi(5'd1, 5'd0, 5));
    emit(addi(5'd2, 5'd0, 5));
    
    emit(beq(5'd1, 5'd2, 8));         // taken: skip next instruction
    emit(addi(5'd3, 5'd0, 99));       // must be squashed
    
    emit(addi(5'd3, 5'd0, 7));        // branch target
    
    emit(bne(5'd1, 5'd2, 8));         // not taken
    
    emit(addi(5'd4, 5'd3, 1));        // x4 = 8
    
    go(35);
    
    check_int(3, 32'd7, "taken branch target");
    check_int(4, 32'd8, "post-branch ALU result");
    check_cnt("branch flushes", n_flush, 1);
    
    
    // -------------------------------------------------------------
    // 9.6 DIV MIXED WITH ALU
    // DIV -> ADD -> SUB -> dependent instruction
    // -------------------------------------------------------------
    begin_test("STRESS: DIV mixed with ALU operations");
    
    emit(addi(5'd1, 5'd0, 100));
    emit(addi(5'd2, 5'd0, 5));
    
    emit(div(5'd3, 5'd1, 5'd2));      // x3 = 20
    emit(addi(5'd4, 5'd3, 10));       // x4 = 30
    emit(sub_(5'd5, 5'd4, 5'd3));     // x5 = 10
    emit(add_(5'd6, 5'd5, 5'd4));     // x6 = 40
    
    go(90);
    
    check_int(3, 32'd20, "DIV result");
    check_int(4, 32'd30, "ADD after DIV");
    check_int(5, 32'd10, "SUB after DIV");
    check_int(6, 32'd40, "dependent ADD");
    
    check_range("DIV ex_stall cycles", n_exs, 30, 36);
    
    
    // -------------------------------------------------------------
    // 9.7 AMO MIXED WITH NORMAL MEMORY OPERATIONS
    // AMOADD -> LW -> SW -> AMOSWAP
    // -------------------------------------------------------------
    begin_test("STRESS: AMO mixed with memory operations");
    
    u_dmem.mem[64] = 32'd10;
    
    emit(addi(5'd4, 5'd0, 256));
    emit(addi(5'd5, 5'd0, 5));
    emit(addi(5'd6, 5'd0, 7));
    
    emit(amoadd_w(5'd1, 5'd4, 5'd5)); // old=10, mem=15
    emit(lw(5'd2, 5'd4, 0));          // x2=15
    emit(sw(5'd2, 5'd4, 4));          // mem[65]=15
    emit(amoswap_w(5'd3, 5'd4, 5'd6));// old=15, mem=7
    
    go(60);
    
    check_int(1, 32'd10, "AMOADD old value");
    check_int(2, 32'd15, "LW after AMOADD");
    check_int(3, 32'd15, "AMOSWAP old value");
    
    check_mem(64, 32'd7, "AMOSWAP final memory");
    check_mem(65, 32'd15, "SW after AMO");
    
    check_cnt("AMO mem_stall cycles", n_mems, 2);
    check_write_count(64, 2, "two atomic writes");
    check_write_count(65, 1, "one normal store");
    
    
    // -------------------------------------------------------------
    // 9.8 FLOATING-POINT MIXED OPERATIONS
    // FADD -> FMUL -> FDIV -> FADD
    // -------------------------------------------------------------
    begin_test("STRESS: mixed floating-point operations");
    
    u_dmem.mem[64] = 32'h3f80_0000;    // 1.0
    u_dmem.mem[65] = 32'h4000_0000;    // 2.0
    
    emit(addi(5'd4, 5'd0, 256));
    
    emit(flw(5'd1, 5'd4, 0));         // f1 = 1.0
    emit(flw(5'd2, 5'd4, 4));         // f2 = 2.0
    emit(nop());
    
    emit(fadd_s(5'd3, 5'd1, 5'd2));   // f3 = 3.0
    emit(fmul_s(5'd4, 5'd3, 5'd2));   // f4 = 6.0
    emit(fdiv_s(5'd5, 5'd4, 5'd2));   // f5 = 3.0
    emit(fadd_s(5'd6, 5'd5, 5'd1));   // f6 = 4.0
    
    go(140);
    
    check_fp(3, 32'h4040_0000, "FADD = 3.0");
    check_fp(4, 32'h40c0_0000, "FMUL = 6.0");
    check_fp(5, 32'h4040_0000, "FDIV = 3.0");
    check_fp(6, 32'h4080_0000, "final FADD = 4.0");
    
    check_range("FP DIV ex_stall cycles", n_exs, 48, 56);
    
    
    // -------------------------------------------------------------
    // 9.9 MIXED RV32IMAF
    // Integer + memory + branch + DIV + AMO + FP
    // -------------------------------------------------------------
    begin_test("STRESS: complete mixed RV32IMAF pipeline");
    
    u_dmem.mem[64] = 32'd5;
    u_dmem.mem[65] = 32'h3f80_0000;    // 1.0
    u_dmem.mem[66] = 32'h4000_0000;    // 2.0
    
    emit(addi(5'd4, 5'd0, 256));
    
    emit(lw(5'd1, 5'd4, 0));          // x1 = 5
    emit(addi(5'd2, 5'd1, 15));       // x2 = 20
    emit(addi(5'd3, 5'd0, 4));
    
    emit(div(5'd5, 5'd2, 5'd3));      // x5 = 5
    
    emit(beq(5'd1, 5'd5, 8));         // taken
    emit(addi(5'd6, 5'd0, 99));       // squashed
    
    emit(amoadd_w(5'd7, 5'd4, 5'd3));// mem[64] = 9, old=5
    
    emit(flw(5'd1, 5'd4, 4));         // f1 = 1.0
    emit(flw(5'd2, 5'd4, 8));         // f2 = 2.0
    emit(nop());
    
    emit(fadd_s(5'd3, 5'd1, 5'd2));   // f3 = 3.0
    
    emit(sw(5'd5, 5'd4, 12));         // mem[67] = 5
    
    go(140);
    
    check_int(1, 32'd5, "integer load");
    check_int(2, 32'd20, "integer ADD");
    check_int(5, 32'd5, "DIV result");
    check_int(6, 32'd0, "branch squashed instruction");
    check_int(7, 32'd5, "AMO old value");
    
    check_mem(64, 32'd9, "AMO memory result");
    check_mem(67, 32'd5, "final integer store");
    
    check_fp(3, 32'h4040_0000, "FP result");
    
    check_cnt("mixed branch flushes", n_flush, 1);
    check_cnt("mixed AMO stalls", n_mems, 1);
    check_write_count(64, 1, "mixed AMO write count");
    check_write_count(67, 1, "mixed SW write count");
    
    // =====================================================================
    $display("--------------------------------------------------------");
    if (errors == 0) $display("HAZARD TB PASS: %0d checks, 0 errors", checks);
    else             $display("HAZARD TB FAIL: %0d checks, %0d errors", checks, errors);
    if (issue_fail)  $display("KNOWN-ISSUE (atomic followed by divide): FAILS -> the bug is real");
    else             $display("KNOWN-ISSUE (atomic followed by divide): passes");
    $finish;
  end

  initial begin
    #5_000_000;
    $display("TIMEOUT");
    $finish;
  end
endmodule