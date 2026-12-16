module crc32_8bit (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        clear,
    input  logic        data_valid,
    input  logic [7:0]  data,
    output logic [31:0] crc
);

  localparam logic [31:0] POLY = 32'hEDB8_8320;

  logic [31: 0] r_rem;
  logic [31: 0] w_temp_rem;
  logic [31: 0] w_next_rem;

  assign crc = ~r_rem;

  always_ff @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      r_rem <= 32'hffff_ffff;
    end else begin
      if (clear) begin
        r_rem <= 32'hffff_ffff;
      end else if (data_valid) begin
        r_rem <= w_next_rem;
      end
    end
  end

  always_comb begin
    w_temp_rem = r_rem;
    for (int i = 0; i < 8; i++) begin
      if (w_temp_rem[0] ^ data[i]) begin
        w_temp_rem = (w_temp_rem >> 1) ^ POLY;
      end else begin
        w_temp_rem = (w_temp_rem >> 1);
      end
    end
    w_next_rem = w_temp_rem;
  end

endmodule
