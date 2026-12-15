`timescale 1ns/1ps
// Self-checking TB for Day51, written from the Issue spec and its decisions (2026-12-09).
// Cycle model: accept in cycle 0, busy in cycles 1..32, out_valid from cycle 33 until out_ready,
// idle (in_ready=1) from the cycle after the output handshake.
// quotient / remainder are checked while out_valid=1. in_ready is not checked while rst_n=0.
// "One trial subtraction per cycle" and "no / or %" are checked by reading the RTL.
module tb;
  logic        clk = 0, rst_n = 1, in_valid = 0, in_ready, is_signed = 0, out_valid, out_ready = 0;
  logic [31:0] dividend = '0, divisor = '0, quotient, remainder;

  seq_divider dut (.*);

  bit run_clk = 0, checking = 0;
  always #5 if (run_clk) clk = ~clk;

  int errs = 0;
  int n_acc = 0, n_out = 0;
  task automatic fail(string s);
    errs++;
    if (errs <= 10) $display("FAIL t=%0t %s in_ready=%b out_valid=%b q=%h r=%h", $time, s, in_ready, out_valid, quotient, remainder);
    if (errs >= 20) begin $display("RESULT FAIL (stopped after 20 errors)"); $finish; end
  endtask

  // RISC-V DIV / DIVU / REM / REMU
  function automatic logic [63:0] ref_div(logic [31:0] dd, logic [31:0] dv, bit sg);
    logic [31:0] q, r;
    if (dv == 0) begin q = '1; r = dd; end
    else if (sg && dd == 32'h8000_0000 && dv == 32'hFFFF_FFFF) begin q = 32'h8000_0000; r = '0; end
    else if (sg) begin q = $signed(dd) / $signed(dv); r = $signed(dd) % $signed(dv); end
    else begin q = dd / dv; r = dd % dv; end
    return {q, r};
  endfunction

  // independent property check (test 5)
  function automatic bit prop_ok(logic [31:0] dd, logic [31:0] dv, bit sg, logic [31:0] q, logic [31:0] r);
    longint x, y, qq, rr;
    if (dv == 0) return 1;
    if (sg && dd == 32'h8000_0000 && dv == 32'hFFFF_FFFF) return 1;
    x  = sg ? longint'($signed(dd)) : longint'(dd);
    y  = sg ? longint'($signed(dv)) : longint'(dv);
    qq = sg ? longint'($signed(q))  : longint'(q);
    rr = sg ? longint'($signed(r))  : longint'(r);
    if (x != qq * y + rr) return 0;
    if ((rr < 0 ? -rr : rr) >= (y < 0 ? -y : y)) return 0;
    if (rr != 0 && ((rr < 0) != (x < 0))) return 0;     // remainder has the dividend's sign
    return 1;
  endfunction

  // ---------------- cycle model ----------------
  int         m_state = 0;     // 0 idle, 1 busy, 2 output
  int         m_c = 0;
  logic [63:0] m_qr;
  logic [31:0] m_dd, m_dv;
  bit         m_sg;
  bit         fire = 0;

  always @(posedge clk) if (checking && rst_n) begin
    case (m_state)
      0: begin
        if (in_ready !== 1'b1)  fail("in_ready not 1 in idle");
        if (out_valid !== 1'b0) fail("out_valid in idle");
      end
      1: begin
        if (in_ready !== 1'b0)  fail($sformatf("in_ready during processing (cycle %0d)", m_c));
        if (out_valid !== 1'b0) fail($sformatf("out_valid at cycle %0d (expected at 33)", m_c));
      end
      default: begin
        if (in_ready !== 1'b0)  fail("in_ready while the result waits");
        if (out_valid !== 1'b1) fail($sformatf("out_valid not 1 at cycle %0d", m_c));
        else begin
          if ({quotient, remainder} !== m_qr)
            fail($sformatf("%s %h / %h: q=%h r=%h expected q=%h r=%h", m_sg ? "signed" : "unsigned",
                           m_dd, m_dv, quotient, remainder, m_qr[63:32], m_qr[31:0]));
          if (!prop_ok(m_dd, m_dv, m_sg, quotient, remainder))
            fail($sformatf("dividend = q * divisor + r or |r| < |divisor| does not hold (%h / %h)", m_dd, m_dv));
        end
      end
    endcase
    fire = 0;
    case (m_state)
      0: if (in_valid) begin
           m_state = 1; m_c = 1; fire = 1; n_acc++;
           m_dd = dividend; m_dv = divisor; m_sg = is_signed;
           m_qr = ref_div(dividend, divisor, is_signed);
         end
      1: begin m_c++; if (m_c == 33) m_state = 2; end
      default: begin
        m_c++;
        if (out_ready) begin m_state = 0; n_out++; end
      end
    endcase
  end

  // ---------------- drivers (negedge) ----------------
  typedef struct { logic [31:0] x, y; bit s; } op_t;
  op_t q[$];
  int rmode = 0;     // 0 out_ready=1, 1 random, 2 long stalls
  int stall = 0;
  bit gap = 0;
  always @(negedge clk) if (run_clk && rst_n) begin
    if (!in_valid || fire) begin
      if (q.size() != 0 && !(gap && $urandom_range(3) == 0)) begin
        op_t o = q.pop_front();
        in_valid = 1; dividend = o.x; divisor = o.y; is_signed = o.s;
      end else begin
        in_valid = 0;
      end
      // all three inputs change right after acceptance (decision 2026-12-09)
      if (fire && !in_valid) begin dividend = ~dividend; divisor = divisor ^ 32'h5A5A_5A5A; is_signed = ~is_signed; end
    end
    case (rmode)
      0: out_ready = 1;
      1: out_ready = $urandom_range(1);
      default: begin
        if (out_valid && stall > 0) begin out_ready = 0; stall--; end
        else begin out_ready = 1; if (out_valid) stall = $urandom_range(80, 20); end
      end
    endcase
  end

  task automatic push(logic [31:0] x, logic [31:0] y, bit s);
    op_t o; o.x = x; o.y = y; o.s = s; q.push_back(o);
  endtask

  task automatic wait_done();
    int g = 0;
    while ((q.size() != 0 || in_valid || m_state != 0) && g < 2000000) begin @(posedge clk); g++; end
    if (g >= 2000000) fail("timeout");
    repeat (3) @(posedge clk);
  endtask

  task automatic reset_mid();
    int at = $urandom_range(33, 1);
    int g = 0;
    while (!(m_state != 0 && m_c >= at) && g < 10000) begin @(posedge clk); g++; end
    if (g >= 10000) fail("reset_mid: transfer never reached the reset point");
    #3;
    rst_n = 0;
    #1;
    if (out_valid !== 1'b0) fail("out_valid not 0 right after async reset");
    q.delete(); in_valid = 0; m_state = 0; m_c = 0;
    repeat (2) @(posedge clk);
    #1;
    if (out_valid !== 1'b0) fail("out_valid not 0 during reset");
    @(negedge clk);
    rst_n = 1;
  endtask

  initial begin
    logic [31:0] edges[$] = '{32'h0, 32'h1, 32'hFFFF_FFFF, 32'h2, 32'h7FFF_FFFF, 32'h8000_0000,
                              32'hFFFF_FFFE, 32'h8000_0001, 32'h3, 32'h7FFF_FFFE};
    // 1. reset with no clock (out_valid only; in_ready is checked after release)
    #2 rst_n = 0;
    #2;
    if (out_valid !== 1'b0) fail("out_valid after async reset with no clock");
    run_clk = 1;
    repeat (3) @(posedge clk);
    @(negedge clk); rst_n = 1;
    checking = 1;          // the model checks in_ready=1 from the first cycle after release
    repeat (2) @(posedge clk);

    // 2. the Issue's table
    rmode = 0;
    push(32'd7, 32'd2, 1);
    push(-32'sd7, 32'd2, 1);
    push(32'd7, -32'sd2, 1);
    push(-32'sd7, -32'sd2, 1);
    push(32'hFFFF_FFFF, 32'd2, 0);
    push(32'd5, 32'd0, 0);
    push(32'd5, 32'd0, 1);
    push(32'h8000_0000, 32'hFFFF_FFFF, 1);
    wait_done();
    // 3. boundary values, signed and unsigned
    foreach (edges[i]) foreach (edges[j]) for (int s = 0; s < 2; s++) push(edges[i], edges[j], s[0]);
    wait_done();
    // 4, 5, 7. random inputs (some with small divisors / zero), random out_ready, gaps
    gap = 1; rmode = 1;
    for (int k = 0; k < 3000; k++) begin
      logic [31:0] y;
      case ($urandom_range(4))
        0: y = 32'($urandom_range(7));                  // includes 0
        1: y = -32'($urandom_range(7));
        2: y = $urandom >> $urandom_range(31);           // various sizes
        default: y = $urandom;
      endcase
      push($urandom >> $urandom_range(2) * 8, y, $urandom);
    end
    wait_done();
    // 8. long stalls on the output
    rmode = 2;
    for (int k = 0; k < 100; k++) push($urandom, $urandom >> $urandom_range(31), $urandom);
    wait_done();
    // 9. reset in the middle
    rmode = 1;
    for (int k = 0; k < 20; k++) begin
      for (int j = 0; j < 3; j++) push($urandom, $urandom >> $urandom_range(31), $urandom);
      reset_mid();
      push($urandom, $urandom >> 4, $urandom);
      wait_done();
    end

    $display("day51 accepted=%0d completed=%0d errors=%0d", n_acc, n_out, errs);
    if (errs == 0) $display("RESULT PASS"); else $display("RESULT FAIL");
    $finish;
  end
endmodule
