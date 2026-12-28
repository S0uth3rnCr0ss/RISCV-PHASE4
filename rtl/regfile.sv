// 32x32 integer register file. x0 is hardwired to zero.
// Combinational read with write-first bypass so a read and a same-cycle
// write to the same address observe the new value (needed because WB and
// ID happen in the same cycle for instructions 3 apart in the pipeline).
module regfile (
    input  logic        clk,
    input  logic        we,
    input  logic [4:0]  ra1,
    input  logic [4:0]  ra2,
    input  logic [4:0]  wa,
    input  logic [31:0] wd,
    output logic [31:0] rd1,
    output logic [31:0] rd2
);

  initial begin 
   for (int i = 1; i < 32; i++) begin
        regs[i] = 32'h0;
    end
  end
        

  logic [31:0] regs [1:31];

  assign rd1 = (ra1 == 5'd0) ? 32'b0 :
               (we && wa == ra1) ? wd : regs[ra1];

  assign rd2 = (ra2 == 5'd0) ? 32'b0 :
               (we && wa == ra2) ? wd : regs[ra2];

  always_ff @(posedge clk) begin
    if (we && wa != 5'd0) regs[wa] <= wd;
  end

endmodule : regfile
