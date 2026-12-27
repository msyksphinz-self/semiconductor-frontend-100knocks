module csr_bank #(
  parameter logic [31: 0] HART_ID = 32'h0
) (
  input  logic         clk,
  input  logic         rst_n,
  input  logic         csr_valid,
  input  logic [ 1: 0] csr_op,
  input  logic [11: 0] csr_addr,
  input  logic [31: 0] wdata,
  input  logic         rs1_is_zero,
  input  logic [ 1: 0] priv,
  output logic [31: 0] rdata,
  output logic         illegal
);

  // encoding: CSR_op: write value, write condition
  // 01: CSRRW, wdata, anytime
  // 10: CSRRS, old | wdata, rs1_is_zero=0
  // 11: CSRRC, old & ~wdata, rs1_is_zero=0
  // 00: Nothing

  logic [31: 0] r_mie;
  logic [31: 0] r_mtvec;
  logic [31: 0] r_mscratch;
  logic [31: 0] r_mhartid;

  logic [31: 0] w_csr_wr_data;
  logic [31: 0] w_wr_bit_mask;

  logic [31: 0] w_old;

  logic w_is_write;
  logic w_is_impl;

  assign w_is_write = (csr_op == 2'b01) | (csr_op[1] & ~rs1_is_zero);

  assign illegal = csr_valid & ((csr_op == 2'b00) |
                                ~w_is_impl |
                                (priv < csr_addr[ 9: 8]) |
                                ((csr_addr[11:10] == 2'b11) & w_is_write));

  always_comb begin
    case (csr_op)
      2'b01:   begin w_csr_wr_data = wdata & w_wr_bit_mask; end
      2'b10:   begin w_csr_wr_data = rdata | (wdata & w_wr_bit_mask); end
      2'b11:   begin w_csr_wr_data = rdata & (~wdata & w_wr_bit_mask); end
      default: begin w_csr_wr_data = 'h0; end
    endcase
  end

  assign rdata = (csr_valid & ~illegal) ? w_old : 'h0;

  always_comb begin
    case (csr_addr)
      12'h304: begin w_old = r_mie;      w_wr_bit_mask = 32'h0000_0888; w_is_impl = 1'b1; end
      12'h305: begin w_old = r_mtvec;    w_wr_bit_mask = 32'hffff_fffd; w_is_impl = 1'b1; end
      12'h340: begin w_old = r_mscratch; w_wr_bit_mask = 32'hffff_ffff; w_is_impl = 1'b1; end
      12'hf14: begin w_old = r_mhartid;  w_wr_bit_mask = 32'h0000_0000; w_is_impl = 1'b1; end
      default: begin w_old = 'h0;        w_wr_bit_mask = 32'h0000_0000; w_is_impl = 1'b0; end
    endcase
  end

  always_ff @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      r_mie      <= 'h0;
      r_mtvec    <= 'h0;
      r_mscratch <= 'h0;
      r_mhartid  <= HART_ID;
    end else begin
      if (csr_valid & ~illegal & w_is_write) begin
        case (csr_addr)
          12'h304: begin r_mie      <= w_csr_wr_data; end
          12'h305: begin r_mtvec    <= w_csr_wr_data; end
          12'h340: begin r_mscratch <= w_csr_wr_data; end
          12'hf14: begin r_mhartid  <= w_csr_wr_data; end
          default: begin end
        endcase
      end
    end
  end

endmodule
