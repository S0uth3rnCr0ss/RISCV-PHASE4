// Behavioral single-port memory for simulation only: asynchronous
// (combinational) read, synchronous byte-enabled write. Used as both the
// instruction and data memory in per-core testbenches. Not synthesizable
// RTL - a real SoC integration replaces this with a cache/bus interface.
module sram_model #(
    parameter int DEPTH_WORDS = 1024
) (
    input  logic        clk,
    input  logic [31:0] addr,
    input  logic [31:0] wdata,
    input  logic [3:0]  byte_en,
    input  logic        we,
    output logic [31:0] rdata
);

  logic [31:0] mem [0:DEPTH_WORDS-1];

    assign rdata = (addr[31:2] < DEPTH_WORDS) ? mem[addr[31:2]] : 32'b0;// assign rdata = mem[addr[31:2]];

  always_ff @(posedge clk) begin
      if (we && addr[31:2] < DEPTH_WORDS) begin //if (we) begin
      if (byte_en[0]) mem[addr[31:2]][7:0]   <= wdata[7:0];
      if (byte_en[1]) mem[addr[31:2]][15:8]  <= wdata[15:8];
      if (byte_en[2]) mem[addr[31:2]][23:16] <= wdata[23:16];
      if (byte_en[3]) mem[addr[31:2]][31:24] <= wdata[31:24];
    end
  end

endmodule : sram_model
