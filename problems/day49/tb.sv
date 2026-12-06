`timescale 1ns/1ps
// Self-checking TB for Day49, written from the Issue spec.
// The reference model computes the true result with 64-bit integers and saturates it.
// Implementation constraints (one shared adder, overflow from carry / sign bits) are checked by reading the RTL.
module tb #(parameter int unsigned WIDTH = 8);
  localparam int unsigned W = WIDTH;
  logic [W-1:0] a = '0, b = '0, y;
  logic         sub = 0, is_signed = 0, sat;

  saturating_addsub #(.WIDTH(WIDTH)) dut (.*);

  int errs = 0;
  longint unsigned checks = 0;

  function automatic longint sx(logic [W-1:0] v);       // signed value
    return v[W-1] ? longint'(v) - (longint'(1) <<< W) : longint'(v);
  endfunction

  task automatic check1(logic [W-1:0] ta, logic [W-1:0] tb_, bit ts, bit tsg);
    longint x, z, r, lo, hi;
    logic [W-1:0] ey;
    bit es;
    a = ta; b = tb_; sub = ts; is_signed = tsg;
    #1;
    x = tsg ? sx(ta) : longint'(ta);
    z = tsg ? sx(tb_) : longint'(tb_);
    r = ts ? x - z : x + z;
    lo = tsg ? -(longint'(1) <<< (W - 1)) : 0;
    hi = tsg ? (longint'(1) <<< (W - 1)) - 1 : (longint'(1) <<< W) - 1;
    es = (r > hi) || (r < lo);
    if (r > hi)      ey = W'(hi);
    else if (r < lo) ey = W'(lo);
    else             ey = W'(r);
    checks++;
    if (y !== ey || sat !== es) begin
      errs++;
      if (errs <= 10)
        $display("FAIL W=%0d %s %s a=%0d b=%0d (true %0d): y=%0d sat=%b expected y=%0d sat=%b",
                 W, tsg ? "signed" : "unsigned", ts ? "sub" : "add", x, z, r,
                 tsg ? sx(y) : longint'(y), sat, tsg ? sx(ey) : longint'(ey), es);
    end
  endtask

  task automatic all4(logic [W-1:0] ta, logic [W-1:0] tb_);
    for (int s = 0; s < 2; s++) for (int g = 0; g < 2; g++) check1(ta, tb_, s[0], g[0]);
  endtask

  // the Issue's table (WIDTH=8)
  task automatic table_check();
    check1(8'd200, 8'd100, 0, 0);
    check1(8'd5,   8'd10,  1, 0);
    check1(8'd200, 8'd100, 1, 0);
    check1(8'd100, 8'd100, 0, 1);
    check1(-8'sd100, -8'sd100, 0, 1);
    check1(8'h80,  8'd1,   1, 1);
    check1(8'd0,   8'h80,  1, 1);
    check1(8'd5,   -8'sd3, 0, 1);
  endtask

  initial begin
    logic [W-1:0] edges[$];
    if (W == 8) table_check();
    if (W <= 8) begin
      // every a, b, sub, is_signed
      for (longint i = 0; i < (longint'(1) << W); i++)
        for (longint j = 0; j < (longint'(1) << W); j++)
          all4(W'(i), W'(j));
    end else begin
      logic [W-1:0] mx = '1, smax = {1'b0, {(W-1){1'b1}}}, smin = {1'b1, {(W-1){1'b0}}};
      edges = '{'0, W'(1), W'(2), mx, mx - 1'b1, mx - W'(2), smax, smax - 1'b1, smin, smin + 1'b1,
                smax >> 1, smin | (smin >> 1), W'(3)};
      foreach (edges[i]) foreach (edges[j]) all4(edges[i], edges[j]);
      // near the boundaries: x + y around the limits
      for (int k = 0; k < 20000; k++) begin
        logic [W-1:0] ra = W'({$urandom, $urandom}), rb;
        case ($urandom_range(3))
          0: rb = mx - ra + W'($urandom_range(4)) - W'(2);       // unsigned add near 2^W
          1: rb = ra + W'($urandom_range(4)) - W'(2);            // sub near 0
          2: rb = smax - ra + W'($urandom_range(4)) - W'(2);     // signed add near +max
          default: rb = W'({$urandom, $urandom});
        endcase
        all4(ra, rb);
      end
    end
    $display("day49 W=%0d checks=%0d errors=%0d", W, checks, errs);
    if (errs == 0) $display("RESULT PASS"); else $display("RESULT FAIL");
    $finish;
  end
endmodule
