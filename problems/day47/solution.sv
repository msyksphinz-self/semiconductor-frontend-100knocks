module rv_downsizer
  (
    input  logic         clk,
    input  logic         rst_n,
    // Input (32-bit input)
    input  logic         s_valid,
    output logic         s_ready,
    input  logic [31: 0] s_data,
    // Output (8-bit output)
    output logic         m_valid,
    input                m_ready,
    output logic [7: 0]  m_data
  );

  logic [2: 0]  r_remain_cnt;
  logic [31: 0] r_data;

  assign s_ready = (r_remain_cnt == 'h0) || ((r_remain_cnt == 'h1) && m_ready);
  assign m_valid = r_remain_cnt != 'h0;
  assign m_data  = r_data[7: 0];

  always_ff @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      r_remain_cnt <= 'h0;
      r_data       <= 'h0;
    end else begin
      if (s_valid & s_ready) begin
        r_remain_cnt <= 4;
        r_data       <= s_data;
      end else if (m_valid & m_ready) begin
        r_remain_cnt <= r_remain_cnt - 'h1;
        r_data       <= {8'h0, r_data[31: 8]};
      end
    end
  end

endmodule

module rv_upsizer
  (
    input  logic         clk,
    input  logic         rst_n,
    // Input (32-bit input)
    input  logic         s_valid,
    output logic         s_ready,
    input  logic [7: 0]  s_data,
    // Output (8-bit output)
    output logic         m_valid,
    input                m_ready,
    output logic [31: 0] m_data
  );

  logic [2: 0]  r_slv_cnt;
  logic [31: 0] r_data;
  always_ff @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      r_slv_cnt <= 3'h0;
    end else begin
      if (m_valid & m_ready) begin
        r_slv_cnt <= s_valid & s_ready ? 'h1 : 'h0;
        r_data    <= s_valid & s_ready ? {s_data[7: 0], 24'h0} : 'h0;
      end else if (s_valid & s_ready) begin
        r_slv_cnt <= r_slv_cnt + 'h1;
        r_data    <= {s_data, r_data[31: 8]};
      end
    end
  end

  assign m_valid = r_slv_cnt == 4;
  assign m_data  = r_data;
  assign s_ready = (r_slv_cnt != 4) || ((r_slv_cnt == 4) && m_ready);

endmodule
