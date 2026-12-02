module spi_master
  #(
    parameter int unsigned CLK_DIV = 4
  )
  (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        mode3,
    input  logic        start_valid,
    output logic        start_ready,
    input  logic [7: 0] tx_data,
    output logic        rx_valid,
    output logic [7: 0] rx_data,

    output logic        sclk,
    output logic        mosi,
    input  logic        miso,
    output logic        cs_n
  );

  typedef enum logic [1: 0] {
    S_IDLE = 0,
    S_MODE3 = 1,
    S_DATA = 2
  } state_t;

  state_t                        r_state;

  logic [$clog2(CLK_DIV+1)-1: 0] r_clk_div_cnt;
  logic [7: 0]                   r_tx_data;
  logic [3: 0]                   r_data_trns_cnt;
  logic [7: 0]                   r_rx_data;
  logic [7: 0]                   r_rx_fin_data;
  logic                          r_mode3;

  always_ff @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      r_tx_data       <= 'h0;
      sclk            <= 1'b0;
      r_clk_div_cnt   <= 'h0;
      r_data_trns_cnt <= 'h0;
      cs_n            <= 1'b1;
      r_state         <= S_IDLE;
      start_ready     <= 1'b1;
      rx_valid        <= 1'b0;
      mosi            <= 1'b0;
    end else begin
      case (r_state)
        S_IDLE: begin
          rx_valid <= 1'b0;
          mosi     <= 1'b0;
          r_mode3  <= mode3;
          sclk     <= r_mode3;
          if (start_valid & start_ready) begin
            r_tx_data <= {tx_data[6: 0], tx_data[0]};
            if (r_mode3) begin
              r_state <= S_MODE3;
            end else begin
              r_state <= S_DATA;
            end
            r_clk_div_cnt   <= CLK_DIV - 1;
            mosi            <= tx_data[7];
            r_data_trns_cnt <= 'h0;
            start_ready     <= 1'b0;
            cs_n            <= 1'b0;
          end
        end
        S_MODE3: begin
          r_clk_div_cnt <= r_clk_div_cnt - 'h1;
          if (r_clk_div_cnt == 'h0) begin
            sclk          <= !sclk;
            r_state       <= S_DATA;
            r_clk_div_cnt <= CLK_DIV - 1;
          end
        end
        S_DATA: begin
          r_clk_div_cnt <= r_clk_div_cnt - 'h1;
          if (r_clk_div_cnt == 'h0) begin
            r_clk_div_cnt <= CLK_DIV - 1;
            if (sclk) begin // 1 to 0: change new value
              if (r_mode3 && (r_data_trns_cnt == 7)) begin
                mosi          <= 1'b0;
                cs_n          <= 1'b1;
                start_ready   <= 1'b1;
                r_state       <= S_IDLE;
                r_rx_fin_data <= r_rx_data;
                rx_valid      <= 1'b1;
              end else begin
                sclk            <= !sclk;
                mosi            <= r_tx_data[7];
                r_tx_data       <= {r_tx_data[6: 0], 1'b0};
                r_data_trns_cnt <= r_data_trns_cnt + 'h1;
              end
            end else begin // 0 to 1: get MISO
              if (r_data_trns_cnt == 8) begin
                mosi          <= 1'b0;
                cs_n          <= 1'b1;
                start_ready   <= 1'b1;
                r_state       <= S_IDLE;
                r_rx_fin_data <= r_rx_data;
                rx_valid      <= 1'b1;
              end else begin
                sclk      <= !sclk;
                r_rx_data <= {r_rx_data[6: 0], miso};
              end
            end
          end
        end
        default: begin
          r_state <= S_IDLE;
        end
      endcase
    end
  end

  assign rx_data = r_rx_fin_data;

endmodule
