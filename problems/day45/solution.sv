module uart_rx
  #(
    parameter int unsigned CLKS_PER_TICK = 54
  )
  (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        rxd,
    output logic        rx_valid,
    input  logic        rx_ready,
    output logic [7: 0] rx_data,
    output logic        frame_error,
    output logic        overrun
  );

  typedef enum logic [2: 0] {
    IDLE = 0,
    START = 1,
    DATA = 2,
    STOP = 3,
    WAIT_HIGH = 4
  } state_t;

  parameter int TICK = CLKS_PER_TICK * 16;

  state_t                   r_state;

  logic [7: 0]              r_rx_data;
  logic [2: 0]              r_rx_cnt;
  logic [$clog2(TICK)-1: 0] r_clk_bit_cnt;

  logic [1: 0]              rxd_2ff;
  logic                     rxd_synced;

  always_ff @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      rxd_2ff <= 2'b11;
    end else begin
      rxd_2ff <= {rxd_2ff[0], rxd};
    end
  end
  assign rxd_synced = rxd_2ff[1];

  always_ff @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      r_state       <= IDLE;
      r_clk_bit_cnt <= 'h0;
    end else begin
      case (r_state)
        IDLE: begin
          if (!rxd_synced) begin
            r_clk_bit_cnt <= CLKS_PER_TICK * 8 - 1;
            r_state       <= START;
          end
        end
        START: begin
          r_clk_bit_cnt <= r_clk_bit_cnt - 1;
          if (r_clk_bit_cnt == 'h0) begin
            if (!rxd_synced) begin
              r_state       <= DATA;
              r_clk_bit_cnt <= CLKS_PER_TICK * 16 - 1;
              r_rx_cnt      <= 7;
            end else begin
              r_state <= IDLE;
            end
          end
        end
        DATA: begin
          r_clk_bit_cnt <= r_clk_bit_cnt - 1;
          if (r_clk_bit_cnt == 'h0) begin
            r_clk_bit_cnt <= CLKS_PER_TICK * 16 - 1;
            r_rx_data     <= {rxd_synced, r_rx_data[7: 1]};
            if (r_rx_cnt != 'h0) begin
              r_rx_cnt <= r_rx_cnt - 'h1;
              r_state  <= DATA;
            end else begin
              r_state <= STOP;
            end
          end
        end
        STOP: begin
          r_clk_bit_cnt <= r_clk_bit_cnt - 1;
          if (r_clk_bit_cnt == 'h0) begin
            if (rxd_synced) begin
              r_state <= IDLE;
            end else begin
              r_state <= WAIT_HIGH;
            end
          end
        end
        WAIT_HIGH: begin
          if (rxd_synced) begin
            r_state <= IDLE;
          end
        end
        default: begin
          r_state <= IDLE;
        end
      endcase
    end
  end

  logic [7: 0] r_rx_out_data;
  logic        r_rx_out_valid;


  always_ff @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      r_rx_out_valid <= 1'b0;
      r_rx_out_data  <= 'h0;
      frame_error    <= 1'b0;
      overrun        <= 1'b0;
    end else begin
      frame_error <= 1'b0;
      overrun     <= 1'b0;
      if ((r_state == STOP) & (r_clk_bit_cnt == 'h0)) begin
        if (!rxd_synced) begin
          frame_error <= 1'b1;
          if (rx_valid & rx_ready) begin
            r_rx_out_valid <= 1'b0;
          end
        end else if (rx_valid & !rx_ready) begin
          overrun <= 1'b1;
        end else begin
          r_rx_out_valid <= 1'b1;
          r_rx_out_data  <= r_rx_data;
        end
      end else if (rx_valid & rx_ready) begin
        r_rx_out_valid <= 1'b0;
      end
    end
  end

  assign rx_valid = r_rx_out_valid;
  assign rx_data  = r_rx_out_data;

endmodule
