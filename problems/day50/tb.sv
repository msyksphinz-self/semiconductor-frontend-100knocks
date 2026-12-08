`timescale 1ns/1ps
// Self-checking TB for Day50, written from the Issue spec.
// - A cycle-accurate model checks in_ready, out_valid every cycle and product while out_valid=1:
//     cycle 0: accept (in_valid && in_ready), cycles 1..32: busy, cycle 33: out_valid=1 until out_ready,
//     the cycle after the output is taken: idle again.
// - The expected product is computed when the operands are accepted (64-bit, mod 2^64).
// Decisions made with the user (Issue #50, 2026-12-07):
//   a, b, a_signed, b_signed are all captured at acceptance; the TB changes all four afterwards.
//   product is not checked while out_valid=0. in_ready is not checked while rst_n=0
//   (out_valid=0 is checked right away); from the first cycle after reset in_ready must be 1.
// Inputs change at posedge+1, outputs are checked at negedge, rst_n changes at posedge+3.
module tb #(parameter int unsigned NCYC = 40000);
  logic        clk = 0, rst_n = 0;
  logic        in_valid = 0, in_ready, a_signed = 0, b_signed = 0, out_valid, out_ready = 0;
  logic [31:0] a = '0, b = '0;
  logic [63:0] product;

  always #5 clk = ~clk;

  seq_multiplier dut (.*);

  int errs = 0;
  task automatic fail(string s);
    errs++;
    if (errs <= 10) $display("FAIL t=%0t %s", $time, s);
    if (errs >= 20) begin $display("RESULT FAIL (stopped after 20 errors)"); $finish; end
  endtask

  function automatic logic [63:0] ref_mul(logic [31:0] x, logic [31:0] z, bit xs, bit zs);
    logic [63:0] ex, ez;
    ex = xs ? {{32{x[31]}}, x} : {32'h0, x};
    ez = zs ? {{32{z[31]}}, z} : {32'h0, z};
    return ex * ez;                                   // low 64 bits of the 128-bit product
  endfunction

  // ---------------- cycle-accurate model ----------------
  typedef enum int {M_IDLE, M_BUSY, M_OUT} mst_t;
  mst_t        mst = M_IDLE;
  int          mt = 0;                    // busy cycle number 1..32
  logic [63:0] mexp;
  logic [31:0] ma, mb; bit mas, mbs;      // operands of the current operation (for messages)
  longint      cyc = 0, acc_cyc = 0;
  bit          pv = 0, pr = 0; logic [63:0] pd;
  int          n_done = 0, n_lat = 0;
  bit          acc_fire = 0, out_fire = 0;
  longint      lat_base = 0;
  bit          pv_prev_valid = 0;

  always @(negedge clk) begin
    cyc++;
    acc_fire = 0; out_fire = 0;
    if (!rst_n) begin
      if (out_valid !== 1'b0) fail($sformatf("out_valid=%b during reset", out_valid));
      mst = M_IDLE; pv = 0;
    end else begin
      if (in_ready !== (mst == M_IDLE))
        fail($sformatf("in_ready=%b exp %b (state %s, busy cycle %0d)", in_ready, mst == M_IDLE, mst.name(), mt));
      if (out_valid !== (mst == M_OUT))
        fail($sformatf("out_valid=%b exp %b (state %s, busy cycle %0d)", out_valid, mst == M_OUT, mst.name(), mt));
      if (mst == M_OUT && product !== mexp)
        fail($sformatf("product=%h exp %h (a=%h b=%h a_signed=%b b_signed=%b)", product, mexp, ma, mb, mas, mbs));
      if (pv && !pr && (out_valid !== 1'b1 || product !== pd))
        fail($sformatf("output changed while out_ready=0 (%h -> %b/%h)", pd, out_valid, product));
      pv = out_valid; pr = out_ready; pd = product;
      case (mst)
        M_IDLE: if (in_valid) begin
          ma = a; mb = b; mas = a_signed; mbs = b_signed;
          mexp = ref_mul(a, b, a_signed, b_signed);
          mst = M_BUSY; mt = 1; acc_cyc = cyc; acc_fire = 1;
        end
        M_BUSY: if (mt == 32) mst = M_OUT; else mt++;
        M_OUT: if (out_ready) begin
          mst = M_IDLE; n_done++; out_fire = 1;
        end
      endcase
      // test 5: latency, measured on the DUT outputs (first out_valid after the acceptance)
      if (out_valid === 1'b1 && !pv_prev_valid) begin
        n_lat++;
        if (cyc - lat_base != 33) fail($sformatf("latency %0d cycles (exp 33)", cyc - lat_base));
      end
      if (in_valid === 1'b1 && in_ready === 1'b1) lat_base = cyc;
      pv_prev_valid = (out_valid === 1'b1);
    end
  end

  always @(negedge rst_n) begin
    pv_prev_valid = 0;
    #1 if (out_valid !== 1'b0) fail("out_valid not cleared by async reset");
  end

  // ---------------- random driver ----------------
  bit auto_drv = 0;
  int vprob = 100, rprob = 100, bprob = 50;   // bprob: % of boundary operands
  logic [31:0] bnd[8] = '{32'h0000_0000, 32'h0000_0001, 32'hFFFF_FFFF, 32'h7FFF_FFFF,
                          32'h8000_0000, 32'h0000_0002, 32'hFFFF_FFFE, 32'h8000_0001};
  function automatic logic [31:0] opnd();
    return ($urandom_range(99) < bprob) ? bnd[$urandom_range(7)] : $urandom;
  endfunction
  always @(posedge clk) begin
    #1;
    if (auto_drv) begin
      // operands and signs change every cycle, also right after an acceptance (test 6)
      a = opnd(); b = opnd(); a_signed = 1'($urandom); b_signed = 1'($urandom);
      in_valid  = ($urandom_range(99) < vprob);
      out_ready = ($urandom_range(99) < rprob);
    end
  end

  // ---------------- helpers ----------------
  task automatic do_reset(int ncyc);
    @(posedge clk); #3 rst_n = 0;
    repeat (ncyc) @(posedge clk);
    #3 rst_n = 1;
  endtask

  task automatic after_reset_check(string when);
    @(negedge clk);
    if (in_ready !== 1'b1 || out_valid !== 1'b0)
      fail($sformatf("%s: in_ready=%b out_valid=%b after reset (exp 1/0)", when, in_ready, out_valid));
  endtask

  // one directed operation; operands are scrambled right after the acceptance
  task automatic one_op(logic [31:0] x, logic [31:0] z, bit xs, bit zs, logic [63:0] lit, bit use_lit);
    @(posedge clk); #1;
    while (in_ready !== 1'b1) begin @(posedge clk); #1; end
    a = x; b = z; a_signed = xs; b_signed = zs; in_valid = 1; out_ready = 1;
    @(posedge clk); #1;
    a = ~x; b = $urandom; a_signed = ~xs; b_signed = ~zs; in_valid = 0;
    while (out_valid !== 1'b1) begin @(posedge clk); #1; end
    @(negedge clk);
    if (use_lit && product !== lit)
      fail($sformatf("table: a=%h b=%h a_signed=%b b_signed=%b product=%h exp %h", x, z, xs, zs, product, lit));
  endtask

  // ---------------- test sequence ----------------
  initial begin
    // test 1
    repeat (3) @(posedge clk);
    #3 rst_n = 1;
    after_reset_check("test1");

    // test 2: the Issue table (expected values written out literally)
    one_op(32'h0000_0003, 32'h0000_0004, 0, 0, 64'h0000_0000_0000_000C, 1);
    one_op(32'hFFFF_FFFF, 32'hFFFF_FFFF, 0, 0, 64'hFFFF_FFFE_0000_0001, 1);
    one_op(32'hFFFF_FFFF, 32'hFFFF_FFFF, 1, 1, 64'h0000_0000_0000_0001, 1);
    one_op(32'hFFFF_FFFF, 32'hFFFF_FFFF, 1, 0, 64'hFFFF_FFFF_0000_0001, 1);
    one_op(32'h8000_0000, 32'h8000_0000, 1, 1, 64'h4000_0000_0000_0000, 1);
    one_op(32'h0000_0000, 32'hFFFF_FFFF, 1, 1, 64'h0000_0000_0000_0000, 1);

    // test 3: every pair of boundary values in all 4 sign combinations (checked by the model)
    foreach (bnd[i]) foreach (bnd[j]) for (int m = 0; m < 4; m++) one_op(bnd[i], bnd[j], m[1], m[0], '0, 0);
    @(posedge clk); #1 out_ready = 1;
    repeat (40) @(posedge clk);

    // test 7: long stall at the output (in_valid kept high: nothing may be accepted)
    auto_drv = 1; vprob = 100; rprob = 0;
    repeat (34 + 100) @(posedge clk);
    if (out_valid !== 1'b1) fail("stall: no output waiting");
    rprob = 100;

    // tests 4, 5, 6: random operands, random valid/ready
    repeat (NCYC) begin
      @(posedge clk);
      if ($urandom_range(199) == 0) begin
        vprob = $urandom_range(10, 100); rprob = $urandom_range(5, 100); bprob = $urandom_range(0, 80);
      end
    end

    // test 8: resets in the middle of an operation and while the output waits
    for (int k = 0; k < 20; k++) begin
      rprob = (k % 2) ? 0 : 50; vprob = 100;
      if (k % 2) wait (mst == M_OUT && rst_n);
      else       wait (mst == M_BUSY && mt == 1 + (k * 7) % 31 && rst_n);
      do_reset($urandom_range(1, 3));
      after_reset_check($sformatf("reset %0d", k));
      rprob = 100;
      repeat ($urandom_range(40, 120)) @(posedge clk);
    end

    // drain
    vprob = 0; rprob = 100;
    repeat (40) @(posedge clk);
    if (mst != M_IDLE) fail("operation left unfinished");
    if (n_done < 1000 || n_lat < 1000) fail($sformatf("only %0d results / %0d latency checks", n_done, n_lat));
    $display("results checked: %0d, latency checks: %0d", n_done, n_lat);
    if (errs == 0) $display("RESULT PASS"); else $display("RESULT FAIL (%0d errors)", errs);
    $finish;
  end

  initial begin
    #20_000_000 $display("RESULT FAIL (timeout)"); $finish;
  end
endmodule
