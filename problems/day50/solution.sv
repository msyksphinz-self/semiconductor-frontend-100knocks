module seq_multiplier
  (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         in_valid,
    output logic         in_ready,
    input  logic [31: 0] a,
    input  logic [31: 0] b,
    input  logic         a_signed,
    input  logic         b_signed,
    output logic         out_valid,
    input  logic         out_ready,
    output logic [63: 0] product
  );

  logic [32: 0] r_ext_a;
  logic [31: 0] r_ext_b;
  logic [5: 0]  r_mul_cnt;
  logic         r_a_signed;
  logic         r_b_signed;

  logic [63: 0] w_product_next;
  logic [32: 0] w_sum;
  logic [32: 0] w_product_high;
  assign w_product_high[32   ] = r_a_signed ? product[63] : 1'b0;
  assign w_product_high[31: 0] = product[63:32];

  always_comb begin
    w_sum = r_ext_b[0] ?
            (r_mul_cnt == 32 && r_b_signed) ? w_product_high - r_ext_a[32: 0] : w_product_high + r_ext_a[32: 0] :
            w_product_high;
    w_product_next = {w_sum[32: 0], product[31: 1]};
  end

  assign in_ready  = r_mul_cnt == 'h0;
  assign out_valid = r_mul_cnt == 33;
  always_ff @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      r_ext_a    <= 'h0;
      r_ext_b    <= 'h0;
      product    <= 'h0;
      r_mul_cnt  <= 'h0;
      r_a_signed <= 1'b0;
      r_b_signed <= 1'b0;
    end else begin
      if (in_valid & in_ready) begin
        r_mul_cnt  <= 'h1;
        product    <= 'h0;
        r_ext_a    <= a_signed ? {a[31], a[31: 0]} : {1'b0, a[31: 0]};
        r_ext_b    <= b;
        r_a_signed <= a_signed;
        r_b_signed <= b_signed;
      end else if (r_mul_cnt == 33) begin
        if (out_valid & out_ready) begin
          r_mul_cnt <= 'h0;
        end
      end else if (r_mul_cnt != 'h0) begin
        product   <= w_product_next;
        r_ext_b   <= {1'b0, r_ext_b[31: 1]};
        r_mul_cnt <= r_mul_cnt + 'h1;
      end
    end
  end

endmodule
