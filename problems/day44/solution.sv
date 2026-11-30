module uart_tx
  #(
    parameter int unsigned CLKS_PER_BIT = 16
  )
  (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        tx_valid,
    output logic        tx_ready,
    input  logic [7: 0] tx_data,
    output logic        txd
  );


  typedef enum logic [2: 0] {
    IDLE = 0,
    START = 1,
    DATA = 2,
    STOP = 3
  } state_t;

  state_t                           r_state;

  logic [7: 0]                      r_tx_data;
  logic [2: 0]                      r_tx_cnt;
  logic [$clog2(CLKS_PER_BIT)-1: 0] r_clk_cnt;

  assign tx_ready = r_state == IDLE;

  always_ff @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      r_state   <= IDLE;
      r_tx_cnt  <= 'h0;
      r_clk_cnt <= 'h0;
      txd       <= 1'b1;
    end else begin
      case (r_state)
        IDLE: begin
          if (tx_valid) begin
            r_state   <= START;
            r_tx_data <= tx_data;
            r_clk_cnt <= CLKS_PER_BIT - 1;
            txd       <= 1'b0; // START-bit
          end
        end
        START: begin
          if (r_clk_cnt == 'h0) begin
            r_state   <= DATA;
            r_clk_cnt <= CLKS_PER_BIT - 1;
            r_tx_cnt  <= 0;
            txd       <= r_tx_data[0]; // D0
          end else begin
            r_clk_cnt <= r_clk_cnt - 1;
          end
        end
        DATA: begin
          if (r_clk_cnt == 'h0) begin
            r_clk_cnt <= CLKS_PER_BIT - 1;
            if (r_tx_cnt == 7) begin
              r_state <= STOP;
              txd     <= 1'b1; // STOP-bit
            end else begin
              r_clk_cnt <= CLKS_PER_BIT - 1;
              r_tx_cnt  <= r_tx_cnt + 'h1;
              txd       <= r_tx_data[r_tx_cnt + 1]; // Dn
            end
          end else begin
            r_clk_cnt <= r_clk_cnt - 1;
          end
        end
        STOP: begin
          if (r_clk_cnt == 'h0) begin
            r_state <= IDLE;
            txd     <= 1'b1;
          end else begin
            r_clk_cnt <= r_clk_cnt - 1;
          end
        end
        default: begin
          r_state <= IDLE;
        end
      endcase
    end
  end

endmodule
