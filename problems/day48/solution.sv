module barrel_shifter
  #(
    parameter int unsigned WIDTH = 32
  )
  (
    input  logic [WIDTH-1: 0]         a,
    input  logic [$clog2(WIDTH)-1: 0] shamt,
    input  logic [2: 0]               op,
    output logic [WIDTH-1: 0]         y
  );

  // op=000: SLL
  // op=001: SRL
  // op=010: SRA
  // op=011: ROL
  // op=100: ROR
  // others: Keep

  logic w_is_left;
  logic w_is_arith;
  logic w_is_logical;
  logic w_is_rotate;

  assign w_is_left    = op == 3'b000 || op == 3'b011;
  assign w_is_arith   = op == 3'b010;
  assign w_is_logical = op == 3'b000 || op == 3'b001;
  assign w_is_rotate  = op == 3'b011 || op == 3'b100;

  logic [WIDTH-1: 0] w_a_tmp[$clog2(WIDTH)+1];
  logic [WIDTH-1: 0] a_rev;
  assign a_rev = {<<{a}};
  assign w_a_tmp[0] = w_is_left ? a_rev : a; // If shift direction is left, reverse bit

  generate for (genvar s = 0; s < $clog2(WIDTH); s++) begin: loop_STAGE
    localparam w = 1 << s;
    logic [w-1: 0] fill_bits;
    assign fill_bits = w_is_rotate  ? w_a_tmp[s][w-1: 0] :
                  w_is_arith   ? {w{w_a_tmp[s][WIDTH-1]}} :
                  'h0;
    assign w_a_tmp[s+1] = shamt[s] ? {fill_bits, w_a_tmp[s][WIDTH-1: w]} : w_a_tmp[s];
  end endgenerate

  logic [WIDTH-1: 0] w_a_last_rev;
  assign w_a_last_rev = {<<{w_a_tmp[$clog2(WIDTH)]}};
  assign y = !(w_is_left || w_is_logical || w_is_arith || w_is_rotate) ? a :
             w_is_left ? w_a_last_rev :
             w_a_tmp[$clog2(WIDTH)];

endmodule
