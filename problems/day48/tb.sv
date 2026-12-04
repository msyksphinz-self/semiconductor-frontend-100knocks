`timescale 1ns/1ps
// Self-checking TB for Day48, written from the Issue spec.
// The reference model uses the SV shift operators (allowed in the TB, not in the RTL).
// Run it once per WIDTH: -GWIDTH=8 (table + every a/shamt/op), 16 / 32 / 64 (boundary + random).
// The implementation rules (no signal-amount <<, >>, >>>; generate-for stages) are checked by reading the RTL.
module tb #(
  parameter int unsigned WIDTH  = 8,
  parameter int unsigned NRAND  = 200000
);
  localparam int unsigned SW = $clog2(WIDTH);

  logic [WIDTH-1:0] a = '0, y;
  logic [SW-1:0]    shamt = '0;
  logic [2:0]       op = '0;

  barrel_shifter #(.WIDTH(WIDTH)) dut (.a, .shamt, .op, .y);

  int errs = 0, nchk = 0;
  localparam string OPN[8] = '{"SLL", "SRL", "SRA", "ROL", "ROR", "op5", "op6", "op7"};

  function automatic logic [WIDTH-1:0] model(logic [WIDTH-1:0] x, int unsigned s, logic [2:0] o);
    logic signed [WIDTH-1:0] sx;
    sx = x;
    case (o)
      3'd0: return x << s;
      3'd1: return x >> s;
      3'd2: return sx >>> s;
      3'd3: return (s == 0) ? x : ((x << s) | (x >> (WIDTH - s)));
      3'd4: return (s == 0) ? x : ((x >> s) | (x << (WIDTH - s)));
      default: return x;
    endcase
  endfunction

  task automatic check(logic [WIDTH-1:0] x, int unsigned s, logic [2:0] o);
    logic [WIDTH-1:0] e;
    a = x; shamt = SW'(s); op = o;
    #1;
    e = model(x, s, o);
    nchk++;
    if (y !== e) begin
      errs++;
      if (errs <= 10) $display("FAIL WIDTH=%0d %s a=%h shamt=%0d: y=%h exp %h", WIDTH, OPN[o], x, s, y, e);
      if (errs >= 20) begin $display("RESULT FAIL (stopped after 20 errors)"); $finish; end
    end
  endtask

  task automatic check_lit(logic [2:0] o, int unsigned s, logic [7:0] e);
    a = WIDTH'(8'b1001_0110); shamt = SW'(s); op = o;
    #1;
    nchk++;
    if (y !== WIDTH'(e)) begin
      errs++;
      $display("FAIL table %s shamt=%0d: y=%b exp %b", OPN[o], s, y, e);
    end
  endtask

  function automatic logic [WIDTH-1:0] rnd();
    logic [WIDTH-1:0] r;
    for (int i = 0; i < WIDTH; i += 32) r[i +: 32] = $urandom;   // WIDTH >= 8; upper slices truncated
    return r;
  endfunction

  logic [WIDTH-1:0] pat[$];
  int unsigned      shs[$];

  initial begin
    if (WIDTH == 8) begin
      // test 1: the Issue table (a = 1001_0110)
      check_lit(3'd0, 3, 8'b1011_0000);
      check_lit(3'd1, 3, 8'b0001_0010);
      check_lit(3'd2, 3, 8'b1111_0010);
      check_lit(3'd3, 3, 8'b1011_0100);
      check_lit(3'd4, 3, 8'b1101_0010);
      for (int o = 0; o < 8; o++) check_lit(3'(o), 0, 8'b1001_0110);
      // test 2 + 4: every a, shamt, op (op 5-7 must give y = a)
      for (int x = 0; x < 256; x++)
        for (int s = 0; s < 8; s++)
          for (int o = 0; o < 8; o++) check(WIDTH'(x), s, 3'(o));
    end else begin
      // test 3: boundary values x boundary shift amounts x all ops
      begin
        logic [WIDTH-1:0] z, msb, lsb, alt;
        z = '0; msb = '0; msb[WIDTH-1] = 1'b1; lsb = '0; lsb[0] = 1'b1;
        for (int i = 0; i < WIDTH; i++) alt[i] = i[0];
        pat.push_back(z);          // all 0
        pat.push_back(~z);         // all 1
        pat.push_back(msb);        // MSB only  (pat[2])
        pat.push_back(lsb);        // LSB only
        pat.push_back(alt);        // 1010...   (pat[4])
        pat.push_back(~alt);       // 0101...
        pat.push_back(~msb);       // 0111...
      end
      repeat (8) pat.push_back(rnd());
      shs = '{0, 1, WIDTH/2 - 1, WIDTH/2, WIDTH - 2, WIDTH - 1};
      for (int k = 0; k < SW; k++) shs.push_back(1 << k);       // each stage alone
      foreach (pat[p]) foreach (shs[s]) for (int o = 0; o < 8; o++) check(pat[p], shs[s], 3'(o));
      // every shamt with a few patterns
      for (int s = 0; s < WIDTH; s++) for (int o = 0; o < 8; o++) begin
        check(pat[2], s, 3'(o)); check(pat[4], s, 3'(o)); check(rnd(), s, 3'(o));
      end
      // random
      repeat (NRAND) check(rnd(), $urandom_range(WIDTH - 1), 3'($urandom_range(7)));
    end
    $display("WIDTH=%0d: %0d checks", WIDTH, nchk);
    if (errs == 0) $display("RESULT PASS"); else $display("RESULT FAIL (%0d errors)", errs);
    $finish;
  end
endmodule
