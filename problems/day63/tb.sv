`timescale 1ns/1ps
// Self-checking TB for Day63, written from the Issue spec. The reference is a pair of queues: committed and tentative words.
// Inputs change at the negedge; outputs are checked (also while in_last / in_drop / out_ready toggle) before every posedge.
module tb;
  parameter int WIDTH = 8, DEPTH = 16;
  logic clk = 0, rst_n = 1, in_valid = 0, in_ready, in_last = 0, in_drop = 0, out_valid, out_ready = 0, out_last;
  logic [WIDTH-1:0] in_data = 0, out_data;
  packet_fifo #(.WIDTH(WIDTH), .DEPTH(DEPTH)) dut (.*);

  int errs = 0, ncom = 0, ndrop = 0, nread = 0, nfull = 0, ndr = 0, nmaxc = 0, nmaxd = 0, n1c = 0, n1d = 0, nrstmid = 0;
  string phase = "reset";
  task automatic fail(string s);
    errs++;
    if (errs <= 8) $display("FAIL t=%0t [%s] %s", $time, phase, s);
    if (errs >= 30) begin $display("RESULT FAIL (stopped after 30 errors)"); $finish; end
  endtask

  typedef logic [WIDTH:0] w_t;                 // {last, data}
  w_t com [$], ten [$];                        // committed / tentative
  bit acc, popped;

  task automatic chk(string s);
    bit er, ev; er = com.size() + ten.size() < DEPTH; ev = com.size() > 0;
    if (in_ready !== er) fail($sformatf("%sin_ready=%b expected %b (committed=%0d tentative=%0d)", s, in_ready, er, com.size(), ten.size()));
    if (out_valid !== ev) fail($sformatf("%sout_valid=%b expected %b (committed=%0d tentative=%0d)", s, out_valid, ev, com.size(), ten.size()));
    else if (ev && {out_last, out_data} !== com[0]) fail($sformatf("%sout_last/out_data=%b/%h expected %b/%h", s, out_last, out_data, com[0][WIDTH], com[0][WIDTH-1:0]));
  endtask
  task automatic cyc(bit v, bit l, bit d, bit r, logic [WIDTH-1:0] x = WIDTH'($urandom));
    int len; w_t w;
    // these inputs must not influence in_ready / out_* in the same cycle
    in_valid = ~v; in_data = ~x; in_last = ~l; in_drop = ~d; out_ready = ~r; #1 chk("(before inputs settle) ");
    in_valid = v; in_data = x; in_last = v ? l : 1'($urandom); in_drop = (v && l) ? d : 1'($urandom); out_ready = r; #1 chk("");
    acc = v && in_ready === 1 && com.size() + ten.size() < DEPTH; popped = r && com.size() > 0;
    if (com.size() + ten.size() == DEPTH) nfull++;
    clk = 1;
    if (popped) begin void'(com.pop_front()); nread++; end
    if (acc) begin
      w = {l, x}; ten.push_back(w);
      if (l) begin
        len = ten.size();
        if (d) begin ndrop++; if (popped) ndr++; if (len == DEPTH) nmaxd++; if (len == 1) n1d++; end
        else begin ncom++; if (len == DEPTH) nmaxc++; if (len == 1) n1c++; foreach (ten[i]) com.push_back(ten[i]); end
        ten.delete();
      end
    end
    #2 chk("(after posedge) "); clk = 0; #1;
  endtask
  task automatic rst(); if (ten.size() > 0) nrstmid++; #1 rst_n = 0; com.delete(); ten.delete(); #1 chk(""); #1 rst_n = 1; #1; endtask
  // send one packet; pr = percent of out_ready, pv = percent of in_valid
  task automatic pkt(int len, bit d, int pv, int pr);
    int t = 0;
    for (int i = 0; i < len; ) begin
      cyc($urandom_range(99) < pv, i == len - 1, i == len - 1 ? d : 1'($urandom), $urandom_range(99) < pr); if (acc) i++;
      if (++t > 50 * DEPTH) begin fail("TB error: packet does not go in"); return; end
    end
  endtask
  task automatic drain(); while (com.size() > 0) cyc(0, 0, 0, 1); endtask
  task automatic expect_n(int c, int t, bit ov, bit ir); in_valid = 0; out_ready = 0; #1 if (com.size() != c || ten.size() != t || out_valid !== ov || in_ready !== ir) fail("Issue table"); endtask

  initial begin
    #1 rst(); repeat (2) cyc(0, 0, 0, 1);
    if (DEPTH == 4) begin
      phase = "Issue table";
      cyc(1, 0, 0, 0); expect_n(0, 1, 0, 1); cyc(1, 1, 0, 0); expect_n(2, 0, 1, 1); cyc(1, 0, 0, 0); expect_n(2, 1, 1, 1); cyc(1, 0, 0, 0); expect_n(2, 2, 1, 0);
      cyc(0, 0, 0, 1); cyc(0, 0, 0, 1); expect_n(0, 2, 0, 1); cyc(1, 1, 1, 0); expect_n(0, 0, 0, 1); cyc(0, 0, 0, 1);
    end
    phase = "every length, commit and drop";
    repeat (3) for (int n = 1; n <= DEPTH; n++) for (int k = 0; k < 4; k++) begin
      pkt(n, k[0], 100, k[1] ? 100 : 0); if (k[1]) repeat (2) cyc(0, 0, 0, 0); drain(); cyc(0, 0, 0, 1);
    end
    phase = "drop leaves committed words alone";
    repeat (4 * DEPTH) begin
      int a; a = $urandom_range(DEPTH - 1, 1); pkt(a, 0, 100, 0); pkt($urandom_range(DEPTH - a, 1), 1, 100, 0); pkt($urandom_range(DEPTH - a, 1), 0, 100, 0); drain();
    end
    phase = "random";
    for (int k = 0; k < 60; k++) begin
      int pv, pr, pd, mx; pv = $urandom_range(100, 20); pr = $urandom_range(100, 15); pd = $urandom_range(80); mx = $urandom_range(DEPTH, 1);
      repeat (40) pkt($urandom_range(9) == 0 ? DEPTH : $urandom_range(mx, 1), $urandom_range(99) < pd, pv, pr);
      if (k % 4 == 3) begin repeat ($urandom_range(DEPTH - 1, 1)) cyc(1, 0, 0, $urandom_range(1)); rst(); end
      else if (k % 4 == 1) drain();
    end
    drain(); repeat (3) cyc(0, 0, 0, 1);
    if (nfull == 0 || ndr == 0 || nmaxc == 0 || nmaxd == 0 || n1c == 0 || n1d == 0 || nrstmid == 0) fail("TB error: a required case never happened");
    $display("day63 W=%0d D=%0d commit=%0d drop=%0d read=%0d drop+read=%0d full=%0d maxlen(c/d)=%0d/%0d len1(c/d)=%0d/%0d reset_mid=%0d errors=%0d", WIDTH, DEPTH, ncom, ndrop, nread, ndr, nfull, nmaxc, nmaxd, n1c, n1d, nrstmid, errs);
    if (errs == 0) $display("RESULT PASS"); else $display("RESULT FAIL");
    $finish;
  end
endmodule
