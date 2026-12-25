`timescale 1ns/1ps
// Self-checking TB for Day57, written from the Issue spec and one decision made with the user (2026-12-25):
//  - the first mem_resp_valid comes at the earliest in the cycle after the mem_req handshake
// A reset during a refill also resets the memory side: no response of the old request arrives afterwards.
// Outputs are compared with a cycle model just before every posedge; inputs change at the negedge.
module tb;
  logic clk = 0, rst_n = 1;
  logic req_valid = 0, req_ready, resp_valid, resp_ready = 0, mem_req_valid, mem_req_ready = 0, mem_resp_valid = 0;
  logic [31:0] req_addr = 0, resp_data, mem_req_addr, mem_resp_data = 0;
  dm_cache dut (.*);
  bit run_clk = 0, checking = 0;
  always #5 if (run_clk) clk = ~clk;

  int errs = 0, nhit = 0, nmiss = 0, nmem = 0, nrstfill = 0;
  string phase = "reset";
  task automatic fail(string s);
    errs++;
    if (errs <= 8) $display("FAIL t=%0t [%s] %s", $time, phase, s);
    if (errs >= 30) begin $display("RESULT FAIL (stopped after 30 errors)"); $finish; end
  endtask

  // ---------------- cycle model ----------------
  typedef enum {IDLE, MREQ, FILL, RESP} st_t;
  st_t st = IDLE;
  bit          m_v [64];
  logic [21:0] m_t [64];
  logic [31:0] m_d [64][4];
  logic [31:0] a = 0;
  int cnt = 0;
  bit acc = 0, done = 0, last_hit = 0;
  function automatic void m_reset(); st = IDLE; cnt = 0; acc = 0; done = 0; foreach (m_v[i]) m_v[i] = 0; endfunction

  always @(posedge clk) if (checking && rst_n) begin
    acc = 0; done = 0;
    if (req_ready     !== (st == IDLE)) fail($sformatf("req_ready=%b expected %b", req_ready, st == IDLE));
    if (resp_valid    !== (st == RESP)) fail($sformatf("resp_valid=%b expected %b", resp_valid, st == RESP));
    if (mem_req_valid !== (st == MREQ)) fail($sformatf("mem_req_valid=%b expected %b", mem_req_valid, st == MREQ));
    if (st == RESP && resp_data !== m_d[a[9:4]][a[3:2]]) fail($sformatf("addr=%h resp_data=%h expected %h", a, resp_data, m_d[a[9:4]][a[3:2]]));
    if (st == MREQ && mem_req_addr !== {a[31:4], 4'h0})  fail($sformatf("mem_req_addr=%h expected %h", mem_req_addr, {a[31:4], 4'h0}));
    case (st)
      IDLE: if (req_valid) begin
        acc = 1; a = req_addr; last_hit = m_v[a[9:4]] && m_t[a[9:4]] == a[31:10];
        if (last_hit) begin st = RESP; nhit++; end else begin st = MREQ; nmiss++; end
      end
      MREQ: if (mem_req_ready) begin st = FILL; cnt = 0; nmem++; end
      FILL: if (mem_resp_valid) begin
        m_d[a[9:4]][cnt] = mem_resp_data; cnt++;
        if (cnt == 4) begin m_v[a[9:4]] = 1; m_t[a[9:4]] = a[31:10]; st = RESP; end
      end
      RESP: if (resp_ready) begin st = IDLE; done = 1; end
    endcase
  end

  // ---------------- one cycle; memory side follows the model state ----------------
  int pmr = 100, pmv = 100, prr = 100;     // percent: mem_req_ready, mem_resp_valid, resp_ready
  task automatic step();
    mem_req_ready  = $urandom_range(99) < pmr;
    mem_resp_valid = (st == FILL) && $urandom_range(99) < pmv;
    mem_resp_data  = $urandom;
    resp_ready     = $urandom_range(99) < prr;
    @(negedge clk);
  endtask
  // one access; expect_hit: 0 miss, 1 hit, -1 do not check (checks the model itself against the Issue table)
  task automatic rd(logic [31:0] ad, int expect_hit = -1);
    int t = 0;
    req_valid = 1; req_addr = ad;
    do begin step(); t++; end while (!acc && t < 50);
    if (!acc) fail("request not accepted");
    if (expect_hit >= 0 && last_hit != expect_hit[0]) fail("TB error: hit / miss differs from the plan");
    while (!done && t < 400) begin
      req_valid = $urandom_range(1); req_addr = $urandom_range(1) ? $urandom : ad ^ (32'h1 << $urandom_range(31));   // must be ignored
      step(); t++;
    end
    req_valid = 0; if (!done) fail("access did not finish");
  endtask
  task automatic rst();
    #2 rst_n = 0; #1 if ({resp_valid, mem_req_valid} !== 2'b00) fail("resp_valid / mem_req_valid not 0 right after async reset");
    m_reset(); req_valid = 0; mem_resp_valid = 0; repeat (2) @(negedge clk); rst_n = 1;
  endtask
  task automatic speed(int a1, int b1, int c1); pmr = a1; pmv = b1; prr = c1; endtask

  logic [31:0] base, x;
  int n0;
  initial begin
    #2 rst_n = 0; #2 if ({resp_valid, mem_req_valid} !== 2'b00) fail("outputs after async reset with no clock");
    run_clk = 1; repeat (3) @(negedge clk); rst_n = 1; checking = 1; repeat (3) step();

    phase = "Issue table"; n0 = nmem;
    rd('h104, 0); rd('h108, 1); rd('h504, 0); rd('h104, 0); rd('h504, 0);
    if (nmem - n0 != 4) fail("TB error: memory request count");
    for (int k = 0; k < 4; k++) begin
      case (k) 0: speed(100, 100, 100); 1: speed(20, 100, 100); 2: speed(100, 30, 100); default: speed(40, 40, 25); endcase
      phase = "all lines and words";
      base = {$urandom} & 32'hFFFF_FC00;
      for (int i = 0; i < 64; i++) rd(base | (i << 4) | $urandom_range(15), k == 0 ? -1 : -1);
      for (int i = 0; i < 256; i++) rd(base | (i << 2) | $urandom_range(3), 1);
      phase = "every tag bit";
      for (int b = 10; b < 32; b++) begin x = $urandom; rd(x); rd(x, 1); rd(x ^ (32'h1 << b), 0); rd(x ^ (32'h1 << b), 1); rd(x, 0); end
      phase = "every index bit";
      for (int b = 4; b < 10; b++) begin x = $urandom; rd(x); rd(x ^ (32'h1 << b)); rd(x, 1); rd(x ^ (32'h1 << b), 1); end
      phase = "reset makes every line miss"; rst();
      for (int i = 0; i < 64; i++) rd(base | (i << 4), 0);
    end
    phase = "reset during a miss";
    for (int k = 0; k < 60; k++) begin
      int stop; stop = k % 6;                       // 0: request waiting, 1..4: refill with 0..3 words, 5: response waiting
      x = $urandom; speed(100, 60, 0); if (stop == 0) pmr = 0;
      if (k % 2) begin prr = 100; rd(x ^ 32'h400); prr = 0; end
      req_valid = 1; req_addr = x; step(); req_valid = 0;
      for (int t = 0; t < 60 && !(stop == 0 ? st == MREQ : stop == 5 ? st == RESP : (st == FILL && cnt == stop - 1)); t++) step();
      if (st == FILL) nrstfill++;
      rst(); speed(100, 100, 100); if (k % 3 == 0) repeat (3) step();
      rd(x, 0); for (int w = 0; w < 4; w++) rd({x[31:4], 2'(w), 2'b00}, 1);
    end
    phase = "random";
    for (int k = 0; k < 40; k++) begin
      logic [31:0] tg [3]; int nx;
      foreach (tg[i]) tg[i] = $urandom; tg[1] = tg[0] ^ (32'h400 << $urandom_range(21)); nx = $urandom_range(7, 1);
      speed($urandom_range(100, 15), $urandom_range(100, 15), $urandom_range(100, 15));
      repeat (200) begin
        rd({tg[$urandom_range(2)][31:10], 6'($urandom_range(nx) * 9), 4'($urandom)});
        if ($urandom_range(3) == 0) repeat ($urandom_range(3)) step();
      end
      if (k % 5 == 4) rst();
    end
    if (nrstfill < 20) fail("TB error: reset during refill was rare");
    $display("day57 hits=%0d misses=%0d mem_requests=%0d reset_in_refill=%0d errors=%0d", nhit, nmiss, nmem, nrstfill, errs);
    if (errs == 0) $display("RESULT PASS"); else $display("RESULT FAIL");
    $finish;
  end
endmodule
