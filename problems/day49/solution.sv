module saturating_addsub
  #(
    parameter int unsigned WIDTH = 8
  )
  (
    input  logic [WIDTH-1: 0] a,
    input  logic [WIDTH-1: 0] b,
    input  logic              sub,
    input  logic              is_signed,
    output logic [WIDTH-1: 0] y,
    output logic              sat
  );

  localparam UNSIGNED_MAX = (1 << WIDTH) - 1;
  localparam SIGNED_MAX   = (1 << (WIDTH-1)) - 1;
  localparam SIGNED_MIN   = {1'b1, {(WIDTH-1){1'b0}}};

  logic [WIDTH: 0] result;
  logic [WIDTH-1: 0] bx;
  assign bx = b ^ {WIDTH{sub}};
  assign result = a + bx + sub;

  always_comb begin
    if (!is_signed) begin
      if (sub & !result[WIDTH]) begin
        y   = 'h0;
        sat = 1'b1;
      end else if (!sub & result[WIDTH]) begin
        y   = UNSIGNED_MAX;
        sat = 1'b1;
      end else begin
        y   = result[WIDTH-1: 0];
        sat = 1'b0;
      end
    end else begin
      if (a[WIDTH-1] == bx[WIDTH-1] && result[WIDTH-1] != a[WIDTH-1]) begin
        if (!a[WIDTH-1]) begin
          y = SIGNED_MAX;
          sat = 1'b1;
        end else begin
          y = SIGNED_MIN;
          sat = 1'b1;
        end
      end else begin
        y = result[WIDTH-1: 0];
        sat = 1'b0;
      end
    end
  end

endmodule
