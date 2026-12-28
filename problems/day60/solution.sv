module age_matrix #(
  parameter int unsigned N = 8
) (
  input  logic                  clk,
  input  logic                  rst_n,
  input  logic                  alloc_valid,
  input  logic [$clog2(N)-1: 0] alloc_idx,
  input  logic                  free_valid,
  input  logic [$clog2(N)-1: 0] free_idx,
  input  logic [N-1: 0]         req,
  output logic [N-1: 0]         valid,
  output logic [N-1: 0]         grant,
  output logic                  grant_valid,
  output logic [$clog2(N)-1: 0] grant_idx
);

  logic [N-1: 0]         r_valid;
  logic [N-1: 0][N-1: 0] r_age;

  always_ff @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      for (int j = 0; j < N; j++) begin
        r_valid[j] <= 1'b0;
        r_age[j]   <= {N{1'b0}};
      end
    end else begin
      if (free_valid) begin
        r_valid[free_idx] <= 1'b0;
      end

      if (alloc_valid) begin
        r_valid [alloc_idx] <= 1'b1;
        for (int i = 0; i < N; i++) begin
          r_age[alloc_idx][i] <= 1'b0;
        end
        for (int j = 0; j < N; j++) begin
          r_age[j][alloc_idx] <= 1'b1;
        end
      end
    end
  end

  logic [N-1: 0] w_cand;
  assign w_cand = req & r_valid;

  always_comb begin
    for (int i = 0; i < N; i++) begin
      grant[i] = w_cand[i];
      for (int j = 0; j < N; j++) begin
        if ((j != i) & w_cand[j] & r_age[j][i]) begin
          grant[i] = 1'b0;
        end
      end
    end
  end

  always_comb begin
    grant_idx = 'h0;
    for (int j = 0; j < N; j++) begin
      if (grant[j]) begin
        grant_idx = $clog2(N)'(j);
      end
    end
  end

  assign grant_valid = |grant;
  assign valid = r_valid;

endmodule
