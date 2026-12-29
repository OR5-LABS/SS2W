// arty_soc.sv - benchmark SoC for SS2W on the Digilent Arty A7-100T.
// All memories are block RAM that is read on the rising clock edge: data one cycle after the address.
//   0x0000_0000 IMEM 64 KB (code, rodata, .data image; data port read-only)
//   0x8000_0000 DRAM 32 KB
//   0x1000_0000 W: UART TX byte        0x1000_0004 R: bit0 = TX busy
//   0x2000_0000 W: done/result (LEDs)  0x2000_0008 R: free-running cycle counter
module arty_soc #(
  parameter int    CLK_HZ     = 100_000_000,
  parameter int    BAUD       = 115_200,
  parameter int    IMEM_WORDS = 16384,
  parameter int    DRAM_WORDS = 8192,
  parameter        MEMFILE    = "firmware.mem",
  parameter        MEMFILE_EVEN = "firmware.mem.even",
  parameter        MEMFILE_ODD  = "firmware.mem.odd"
)(
  input  wire         clk,
  input  wire         rst,
  output wire         serial_tx,
  output logic [31:0] result,
  output logic        done
);
  localparam int IAW = $clog2(IMEM_WORDS), DAW = $clog2(DRAM_WORDS);

  wire [31:0] imem_addr_e, imem_addr_o, dmem_addr, dmem_wdata;
  wire        imem_en, dmem_re, dmem_we;
  wire [3:0]  dmem_be;
  logic [31:0] ie, io, dmem_rdata;

  ss2w_core u_core (
    .clk, .rst, .imem_addr_e, .imem_addr_o, .imem_rdata_e(ie), .imem_rdata_o(io),
    .dmem_addr, .dmem_re, .dmem_we, .dmem_be, .dmem_wdata, .dmem_rdata,
    .mem_stall(1'b0), .imem_en, .irq_timer(1'b0), .irq_soft(1'b0), .irq_ext(1'b0),
    .retA_valid(), .retA_pc(), .retA_instr(), .retA_rd_we(), .retA_rd(), .retA_val(),
    .retB_valid(), .retB_pc(), .retB_instr(), .retB_rd_we(), .retB_rd(), .retB_val());

  // ---- memories ----------------------------------------------------------
  // Even and odd instruction words sit in separate banks, so that the core gets two
  // neighbouring words per cycle at any word address. firmware.mem is split into
  // firmware.mem.even / .odd by the build scripts. The second port of each bank is the
  // read-only data port.
  (* ram_style = "block" *) logic [31:0] imem_e [0:IMEM_WORDS/2-1];
  (* ram_style = "block" *) logic [31:0] imem_o [0:IMEM_WORDS/2-1];
  initial begin $readmemh(MEMFILE_EVEN, imem_e); $readmemh(MEMFILE_ODD, imem_o); end
  logic [31:0] de, dodd, dram_q, per_q;
  logic [2:0]  sel_q;                 // what the data port read: 0 even, 1 odd, 2 DRAM, 3 device
  always_ff @(posedge clk) if (imem_en) ie   <= imem_e[imem_addr_e[IAW+1:3]];
  always_ff @(posedge clk) if (imem_en) io   <= imem_o[imem_addr_o[IAW+1:3]];
  always_ff @(posedge clk) de   <= imem_e[dmem_addr[IAW+1:3]];
  always_ff @(posedge clk) dodd <= imem_o[dmem_addr[IAW+1:3]];
  (* ram_style = "block" *) logic [31:0] dram [0:DRAM_WORDS-1];
  wire [DAW-1:0] didx = dmem_addr[DAW+1:2];
  always_ff @(posedge clk) dram_q <= dram[didx];
  always_ff @(posedge clk)
    for (int i = 0; i < 4; i++)
      if (dmem_we && !rst && dmem_addr[31] && dmem_be[i]) dram[didx][8*i +: 8] <= dmem_wdata[8*i +: 8];

  // ---- peripherals --------------------------------------------------------
  logic [31:0] cycles;
  always_ff @(posedge clk) cycles <= rst ? 32'd0 : cycles + 32'd1;
  // writes to the devices take effect one cycle after the access
  logic        tx_write, done_write;
  logic [31:0] wdata_q;
  always_ff @(posedge clk) begin
    tx_write   <= !rst && dmem_we && dmem_addr[31:28] == 4'h1 && !dmem_addr[2];
    done_write <= !rst && dmem_we && dmem_addr[31:28] == 4'h2 && !dmem_addr[3];
    wdata_q    <= dmem_wdata;
  end

  localparam int DIV = CLK_HZ / BAUD;
  logic [9:0] tx_shift;
  logic [3:0] tx_bits;
  logic [15:0] tx_cnt;
  wire tx_busy     = (tx_bits != 0);
  wire tx_status   = tx_busy || tx_write;           // a byte on its way counts as busy
  assign serial_tx = tx_busy ? tx_shift[0] : 1'b1;
  always_ff @(posedge clk) begin
    if (rst) begin
      tx_bits <= 0; tx_cnt <= 0; tx_shift <= '1;
    end else if (tx_write && !tx_busy) begin
      tx_shift <= {1'b1, wdata_q[7:0], 1'b0}; tx_bits <= 4'd10; tx_cnt <= 16'(DIV-1);
    end else if (tx_busy) begin
      if (tx_cnt == 0) begin
        tx_shift <= {1'b1, tx_shift[9:1]}; tx_bits <= tx_bits - 4'd1; tx_cnt <= 16'(DIV-1);
      end else tx_cnt <= tx_cnt - 16'd1;
    end
  end
  always_ff @(posedge clk) begin
    if (rst) begin done <= 1'b0; result <= '0; end
    else if (done_write) begin done <= 1'b1; result <= wdata_q; end
  end

  always_ff @(posedge clk) begin
    sel_q <= dmem_addr[31] ? 3'd2 : (dmem_addr[28] || dmem_addr[29]) ? 3'd3 : {2'b00, dmem_addr[2]};
    per_q <= dmem_addr[28] ? {31'd0, tx_status} : cycles;
  end
  assign dmem_rdata = (sel_q == 3'd2) ? dram_q : (sel_q == 3'd3) ? per_q : (sel_q == 3'd1) ? dodd : de;

`ifdef VERILATOR
  always @(posedge clk) if (!rst && tx_write && !tx_busy) $write("%c", wdata_q[7:0]);
`endif
endmodule
