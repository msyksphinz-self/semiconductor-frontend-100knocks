`timescale 1ns/1ps
// Self-checking TB for Day60, written from the Issue spec. The reference is an ordered list (oldest first).
// In the low phase of every cycle several req patterns are applied combinationally and all outputs are checked.
module tb;
  parameter int N = 8;
  localparam int W = $clog2(N);
  logic clk = 0, rst_n = 1, alloc_valid = 0, free_valid = 0, grant_valid;
  logic [W-1:0] alloc_idx = 0, free_idx = 0, grant_idx;
  logic [N-1:0] req = 0, valid, grant;
  age_matrix #(.N(N)) dut (.*);

  int errs = 0, nal = 0, nfr = 0, nsame = 0, ndiff = 0, nsel = 0, nfull = 0, ninv = 0;
  string phase = "reset";
  task automatic fail(string s);
    errs++;
    if (errs <= 8) $display("FAIL t=%0t [%s] %s", $time, phase, s);
    if (errs >= 30) begin $display("RESULT FAIL (stopped after 30 errors)"); $finish; end
  endtask

  int q [$];                                  // valid entries, oldest first
  function automatic bit has(int i); foreach (q[k]) if (q[k] == i) return 1; return 0; endfunction
  function automatic void del(int i); foreach (q[k]) if (q[k] == i) begin q.delete(k); return; end endfunction

  task automatic sel(logic [N-1:0] r);
    logic [N-1:0] eg, ev; int ei; eg = 0; ev = 0; ei = 0;
    foreach (q[k]) ev[q[k]] = 1;
    foreach (q[k]) if (r[q[k]]) begin eg[q[k]] = 1; ei = q[k]; break; end
    req = r; #0.1; nsel++; if ((r & ~ev) != 0) ninv++;
    if (valid !== ev) fail($sformatf("valid=%b expected %b", valid, ev));
    if (grant !== eg || grant_valid !== (eg != 0) || grant_idx !== W'(ei))
      fail($sformatf("valid=%b req=%b: grant=%b grant_valid=%b grant_idx=%0d, expected %b %b %0d", ev, r, grant, grant_valid, grant_idx, eg, eg != 0, ei));
  endtask
  // look at the whole order: take the oldest away one by one, then some random patterns
  task automatic look();
    logic [N-1:0] r; r = '1; sel(r); foreach (q[k]) begin r[q[k]] = 0; sel(r); end
    repeat (4) sel(N'($urandom)); sel(0);
  endtask
  task automatic cyc(int al, int fr);        // -1: no operation
    look();
    alloc_valid = al >= 0; alloc_idx = al >= 0 ? W'(al) : W'($urandom_range(N - 1));
    free_valid = fr >= 0; free_idx = fr >= 0 ? W'(fr) : W'($urandom_range(N - 1));
    #1 look();                               // operations must not be visible before the posedge
    clk = 1;
    if (fr >= 0) begin nfr++; del(fr); end
    if (al >= 0) begin nal++; if (has(al)) fail("TB error: contract"); q.push_back(al); if (al == fr) nsame++; else if (fr >= 0) ndiff++; end
    if (q.size() == N) nfull++;
    #1 look(); #1 clk = 0; alloc_valid = 0; free_valid = 0;
  endtask
  task automatic rst(); #1 rst_n = 0; q.delete(); #1 look(); #1 rst_n = 1; #1; endtask
  task automatic drain(); while (q.size() > 0) cyc(-1, q[$urandom_range(q.size() - 1)]); endtask

  initial begin
    #1 rst(); look();                        // no clock edge so far: the reset must be asynchronous
    if (N >= 4) begin
      phase = "Issue table";
      cyc(2, -1); cyc(0, -1); cyc(3, -1); sel(N'('b1101)); if (grant_idx !== 2) fail("table row 3"); sel(N'('b1001)); if (grant_idx !== 0) fail("table row 4");
      cyc(-1, 2); cyc(1, -1); sel(N'('b1010)); if (grant_idx !== 3) fail("table row 6"); cyc(0, 0); sel(N'('b0011)); if (grant_idx !== 1) fail("table row 7");
      drain();
    end
    phase = "fill in random order, then replace and drain";
    repeat (40) begin
      int p [N]; foreach (p[i]) p[i] = i; p.shuffle();
      foreach (p[i]) cyc(p[i], -1);
      repeat ($urandom_range(2 * N)) begin int x; x = $urandom_range(N - 1); cyc(x, x); end
      if ($urandom_range(1)) while (q.size() > 0) cyc(-1, q[0]); else drain();
    end
    phase = "random";
    for (int k = 0; k < 30; k++) begin
      int pa, pf; pa = $urandom_range(100, 20); pf = $urandom_range(100, 10);
      repeat (100) begin
        int al, fr, e [$]; al = -1; fr = -1; e.delete();
        if ($urandom_range(99) < pf) fr = $urandom_range(9) == 0 ? $urandom_range(N - 1) : q.size() > 0 ? q[$urandom_range(q.size() - 1)] : -1;
        for (int i = 0; i < N; i++) if (!has(i) || i == fr) e.push_back(i);
        if ($urandom_range(99) < pa && e.size() > 0) al = (fr >= 0 && $urandom_range(3) == 0) ? fr : e[$urandom_range(e.size() - 1)];
        cyc(al, fr);
      end
      if (k % 5 == 4) rst();
    end
    look();
    if (nsame == 0 || ndiff == 0 || nfull == 0 || ninv == 0) fail("TB error: a required case never happened");
    $display("day60 N=%0d alloc=%0d free=%0d same_idx=%0d other_idx=%0d full=%0d selects=%0d errors=%0d", N, nal, nfr, nsame, ndiff, nfull, nsel, errs);
    if (errs == 0) $display("RESULT PASS"); else $display("RESULT FAIL");
    $finish;
  end
endmodule
