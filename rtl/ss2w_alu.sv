// ============================================================================
// ss2w_alu.sv — RV32I ALU: one adder/subtractor (also used by the set-less-than
// instructions), one right shifter (left shifts run through it bit-reversed), logic.
// op is the instruction's funct3; alt selects SUB / SRA. What selects the result comes decoded
// from registers: u_add, u_sh and u_lg (none of them: SLT, SLTU), sub, left.
// ============================================================================
`include "three_sipp_esr_pkg.sv"

module ss2w_alu
  import three_sipp_esr_pkg::*;
(
  input  logic [2:0]      op,
  input  logic            alt,
  input  logic            u_add, u_sh, u_lg, sub, left,
  input  logic [XLEN-1:0] a,
  input  logic [XLEN-1:0] b,
  output logic [XLEN-1:0] y
);
  function automatic logic [31:0] rev(input logic [31:0] v);
    for (int i = 0; i < 32; i++) rev[i] = v[31-i];
  endfunction
  wire        slt  = !u_add && !u_sh && !u_lg;
  // keep: synthesis otherwise folds the shifter into this carry chain
  (* keep = "true" *) wire [32:0] sum;
  assign      sum  = {1'b0, a} + {1'b0, b ^ {32{sub}}} + {32'd0, sub};
  wire        ltu  = !sum[32];
  wire        lt   = (!op[0] && (a[31] ^ b[31])) ? a[31] : ltu;      // SLT is signed, SLTU not
  wire signed [32:0] shin = {!left && alt && a[31], left ? rev(a) : a};
  wire [32:0] shr  = $unsigned(shin >>> b[4:0]);
  (* keep = "true" *) wire [31:0] sh;
  assign      sh   = left ? rev(shr[31:0]) : shr[31:0];
  wire [31:0] lg   = !op[1] ? (a ^ b) : op[0] ? (a & b) : (a | b);
  assign y = ({32{u_add}} & sum[31:0]) | ({32{u_sh}} & sh) | ({32{u_lg}} & lg) | {31'd0, slt && lt};
endmodule
