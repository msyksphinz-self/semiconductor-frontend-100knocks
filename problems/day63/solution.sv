module packet_fifo #(
  parameter int unsigned WIDTH = 8,
  parameter int unsigned DEPTH = 16
) (
  input  logic              clk,
  input  logic              rst_n,
  input  logic              in_valid,
  output logic              in_ready,
  input  logic [WIDTH-1: 0] in_data,
  input  logic              in_last,
  input  logic              in_drop,
  output logic              out_valid,
  input  logic              out_ready,
  output logic [WIDTH-1: 0] out_data,
  output logic              out_last
);

  logic [WIDTH-1: 0]         r_mem[DEPTH];
  logic [DEPTH-1: 0]         r_last;

  logic [$clog2(DEPTH): 0]   r_head;
  logic [$clog2(DEPTH): 0]   r_tail;
  logic [$clog2(DEPTH): 0]   r_fixed_tail;

  logic                      w_full;

  logic [$clog2(DEPTH)-1: 0] w_tail_idx;
  logic [$clog2(DEPTH)-1: 0] w_head_idx;
  assign w_tail_idx = r_tail[$clog2(DEPTH)-1: 0];
  assign w_head_idx = r_head[$clog2(DEPTH)-1: 0];

  always_ff @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      r_head       <= 'h0;
      r_fixed_tail <= 'h0;
      r_tail       <= 'h0;
      r_last       <= 'h0;
    end else begin
      if (in_valid & in_ready) begin
        r_tail            <= r_tail + 'h1;
        r_mem[w_tail_idx] <= in_data;
        r_last[w_tail_idx] <= in_last;
        if (in_last) begin
          if (in_drop) begin
            r_tail <= r_fixed_tail;
          end else begin
            r_fixed_tail       <= r_tail + 'h1;
          end
        end
      end

      if (out_valid & out_ready) begin
        r_head <= r_head + 'h1;
      end
    end
  end

  assign w_full = (r_head[$clog2(DEPTH)] != r_tail[$clog2(DEPTH)]) &
                  (w_head_idx == w_tail_idx);

  assign out_valid = r_fixed_tail != r_head;
  assign out_data  = r_mem [w_head_idx];
  assign out_last  = r_last[w_head_idx];

  assign in_ready  = !w_full;

endmodule
