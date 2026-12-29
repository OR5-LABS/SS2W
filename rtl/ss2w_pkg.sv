// ss2w_pkg.sv - types shared by the fetch unit and the core.
`ifndef SS2W_PKG_SV
`define SS2W_PKG_SV
package ss2w_pkg;
  localparam int unsigned BHTW = 12;        // index bits of each of the two counter banks

  // one instruction in the queue between fetch and decode
  typedef struct packed {
    logic [31:0]     instr;                 // expanded to 32 bits; an illegal 16-bit code stays as it is
    logic [31:1]     pc;
    logic            comp;                  // it was a 16-bit instruction
    logic            ptaken;                // fetch went on at ptgt after it
    logic [31:1]     ptgt;
    logic [BHTW-1:0] bidx;                  // counter that was read for it
    logic [1:0]      ctr;
  } qent_t;

  // predictor entry types
  localparam logic [1:0] BT_NONE = 2'd0, BT_BRANCH = 2'd1, BT_JUMP = 2'd2, BT_RET = 2'd3;
endpackage
`endif
