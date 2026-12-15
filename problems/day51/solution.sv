module seq_divider
  (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         in_valid,
    output logic         in_ready,
    input  logic [31: 0] dividend,
    input  logic [31: 0] divisor,
    input  logic         is_signed,
    output logic         out_valid,
    input  logic         out_ready,
    output logic [31: 0] quotient,
    output logic [31: 0] remainder
  );

  logic         r_a_minus;
  logic         r_b_minus;
  logic [63: 0] r_a_unsigned;
  logic [63: 0] w_a_next;
  logic [31: 0] r_b_unsigned;

  typedef enum logic [1: 0] {
    IDLE = 0,
    EXEC = 1,
    FIN = 2
  } state_t;
  state_t      r_state;
  logic [5: 0] r_exec_counter;

  assign out_valid = r_state == FIN;
  assign in_ready  = r_state == IDLE;
  assign quotient = r_b_unsigned == 'h0 ? 'hFFFF_FFFF :
                    r_a_minus ^ r_b_minus ? ~r_a_unsigned[31: 0] + 'h1 : r_a_unsigned[31: 0];
  assign remainder = r_a_minus ? ~r_a_unsigned[63:32] + 'h1 : r_a_unsigned[63:32];

  always_ff @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      r_state        <= IDLE;
      r_a_minus      <= 'h0;
      r_b_minus      <= 'h0;
      r_a_unsigned   <= 'h0;
      r_b_unsigned   <= 'h0;
      r_exec_counter <= 'h0;
    end else begin
      case (r_state)
        IDLE : begin
          if (in_valid & in_ready) begin
            r_state             <= EXEC;
            r_exec_counter      <= 'h0;
            r_a_minus           <= is_signed & dividend[31];
            r_b_minus           <= is_signed & divisor [31];
            r_a_unsigned[63:32] <= 'h0;
            r_a_unsigned[31: 0] <= is_signed & dividend[31] ? ~dividend + 'h1 : dividend;
            r_b_unsigned        <= is_signed & divisor [31] ? ~divisor + 'h1 : divisor;
          end
        end
        EXEC : begin
          r_a_unsigned   <= w_a_next;
          r_exec_counter <= r_exec_counter + 'h1;
          if (r_exec_counter == 31) begin
            r_state <= FIN;
          end
        end
        FIN : begin
          if (out_valid & out_ready) begin
            r_state <= IDLE;
          end
        end
        default : begin
          r_state <= IDLE;
        end
      endcase
    end
  end

  logic [64: 0] w_shifted;
  logic [32: 0] w_trial;
  always_comb begin
    w_shifted = {r_a_unsigned, 1'b0};
    w_trial   = w_shifted[64:32] - {1'b0, r_b_unsigned};
    if (!w_trial[32]) begin
      w_a_next = {w_trial[31: 0], w_shifted[31: 1], 1'b1};
    end else begin
      w_a_next = {w_shifted[63:32], w_shifted[31: 1], 1'b0};
    end
  end

endmodule
