// ============================================================================
// ss2w_regfile.sv - 32 x 32 register file with 4 read and 2 write ports.
// Each write port has its own LUT memory; a bit for each register tells which of the two
// holds the newer value. x0 is never written and reads as zero from the initial contents.
// The two write ports never write the same register in one cycle.
// ============================================================================
module ss2w_regfile (
  input  logic        clk,
  input  logic [4:0]  ra [0:3],
  output logic [31:0] rd [0:3],
  input  logic        wea, web,
  input  logic [4:0]  waa, wab,
  input  logic [31:0] wda, wdb
);
  (* ram_style = "distributed" *) logic [31:0] ma [0:31];
  (* ram_style = "distributed" *) logic [31:0] mb [0:31];
  logic [31:0] newer_b = 32'd0;
  integer i;
  initial for (i = 0; i < 32; i = i + 1) begin ma[i] = 32'd0; mb[i] = 32'd0; end
  always_ff @(posedge clk) begin
    if (wea) begin ma[waa] <= wda; newer_b[waa] <= 1'b0; end
    if (web) begin mb[wab] <= wdb; newer_b[wab] <= 1'b1; end
  end
  generate for (genvar g = 0; g < 4; g++) begin : g_rd
    assign rd[g] = newer_b[ra[g]] ? mb[ra[g]] : ma[ra[g]];
  end endgenerate
endmodule
