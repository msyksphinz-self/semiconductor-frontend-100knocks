`timescale 1ns/1ps
// Self-checking TB for Day58, written from the Issue spec.
// It models rename (allocate), commit (free the old register) and branch misprediction (restore a saved head_ptr).
// Outputs are checked just before every posedge; inputs change at the negedge.
// head_ptr is treated as an opaque value: it is saved, checked for consistency and given back as restore_ptr.
module tb;
  parameter int NUM_PREG = 64, NUM_AREG = 32;
  localparam int NF = NUM_PREG - NUM_AREG, PW = $clog2(NUM_PREG), TW = $clog2(NF) + 1;
  logic clk = 0, rst_n = 1, alloc_valid, alloc_ready = 0, free_valid = 0, restore_valid = 0;
  logic [PW-1:0] alloc_preg, free_preg = 0;
  logic [TW-1:0] head_ptr, restore_ptr = 0;
  free_list #(.NUM_PREG(NUM_PREG), .NUM_AREG(NUM_AREG)) dut (.*);
  always #5 clk = ~clk;

  int errs = 0, nalloc = 0, nfree = 0, nrest = 0, nboth = 0, nempty = 0, nblocked = 0, nfullrest = 0;
  string phase = "reset";
  task automatic fail(string s);
    errs++;
    if (errs <= 8) $display("FAIL t=%0t [%s] %s", $time, phase, s);
    if (errs >= 30) begin $display("RESULT FAIL (stopped after 30 errors)"); $finish; end
  endtask

  // ---------------- model: circular buffer with unbounded head / tail counters ----------------
  int mh = 0, mt = NF;
  int buf_m [NF];
  bit seen [2*NF]; logic [TW-1:0] pv [2*NF];
  // in-flight instructions, oldest first
  typedef struct { bit br; int areg; int pnew; int pold; int h; logic [TW-1:0] ck; } ins_t;
  ins_t rob [$];
  int cmap [NUM_AREG], smap [NUM_AREG];
  bit used [NUM_PREG];                 // held by the committed map or by an in-flight instruction, from DUT outputs
  bit did_alloc; int got;

  task automatic m_reset();
    mh = 0; mt = NF; rob.delete();
    foreach (buf_m[i]) buf_m[i] = NUM_AREG + i;
    foreach (seen[i]) seen[i] = 0;
    foreach (used[i]) used[i] = i < NUM_AREG;
    foreach (cmap[i]) begin cmap[i] = i; smap[i] = i; end
  endtask

  // one cycle. br: a branch is renamed just before the allocation. commit: retire the oldest instruction.
  // rs >= 0: branch rob[rs] was mispredicted, everything younger is removed.
  task automatic cyc(bit want, bit br, bit commit, int rs = -1, int areg = -1);
    ins_t e, c; bit ev; int cnt;
    alloc_ready = want; free_valid = 0; free_preg = PW'($urandom); restore_valid = rs >= 0;
    restore_ptr = rs >= 0 ? rob[rs].ck : TW'($urandom);
    if (commit && rob.size() == 0) commit = 0;
    if (commit) begin c = rob[0]; if (!c.br) begin free_valid = 1; free_preg = PW'(c.pold); end end
    @(posedge clk);
    did_alloc = 0; ev = (mt != mh) && rs < 0;
    if (alloc_valid !== ev) fail($sformatf("alloc_valid=%b expected %b (free=%0d restore=%b)", alloc_valid, ev, mt - mh, restore_valid));
    if (ev && alloc_preg !== PW'(buf_m[mh % NF])) fail($sformatf("alloc_preg=%0d expected %0d", alloc_preg, buf_m[mh % NF]));
    if (!seen[mh % (2*NF)]) begin seen[mh % (2*NF)] = 1; pv[mh % (2*NF)] = head_ptr; if ($isunknown(head_ptr)) fail("head_ptr unknown"); end
    else if (head_ptr !== pv[mh % (2*NF)]) fail($sformatf("head_ptr=%0d expected %0d", head_ptr, pv[mh % (2*NF)]));
    if (mt == mh) nempty++; if (want && rs >= 0 && mt != mh) nblocked++;
    if (rs >= 0) begin
      nrest++; if (free_valid) nboth++;
      while (rob.size() > rs + 1) begin e = rob.pop_back(); if (!e.br) used[e.pnew] = 0; end
      mh = rob[rs].h; if (mt - mh == NF) nfullrest++;
    end else begin
      if (br) begin e = '{br: 1, areg: 0, pnew: 0, pold: 0, h: mh, ck: head_ptr}; rob.push_back(e); end
      if (want && ev) begin
        did_alloc = 1; got = int'(alloc_preg); nalloc++;
        if (used[got]) fail($sformatf("preg %0d allocated while still in use", got));
        used[got] = 1;
        e.br = 0; e.areg = areg >= 0 ? areg : $urandom_range(NUM_AREG - 1); e.pnew = got; e.pold = smap[e.areg]; e.h = 0; e.ck = 0;
        smap[e.areg] = got; rob.push_back(e); mh++;
      end
    end
    if (commit) begin
      void'(rob.pop_front());
      if (!c.br) begin nfree++; cmap[c.areg] = c.pnew; used[c.pold] = 0; buf_m[mt % NF] = c.pold; mt++; end
    end
    if (rs >= 0) begin smap = cmap; foreach (rob[i]) if (!rob[i].br) smap[rob[i].areg] = rob[i].pnew; end
    cnt = 0; foreach (used[i]) cnt += int'(used[i]);
    if (cnt + mt - mh != NUM_PREG) fail($sformatf("registers lost: in use %0d, free %0d", cnt, mt - mh));
    @(negedge clk);
  endtask
  task automatic idle(int n); repeat (n) cyc(0, 0, 0); endtask
  task automatic drain(); while (rob.size() > 0) cyc(0, 0, 1); endtask
  task automatic rst();
    #2 rst_n = 0; m_reset(); alloc_ready = 0; free_valid = 0; restore_valid = 0;
    repeat ($urandom_range(2)) @(negedge clk); #1 rst_n = 1; @(negedge clk);
  endtask
  // use all free registers: this also reads out the whole buffer
  task automatic take_all(); while (mt != mh) cyc(1, 0, 0); cyc(1, 0, 0); cyc(1, 0, 0); endtask

  initial begin
    rst(); phase = "order after reset"; idle(2); take_all();
    phase = "restart after empty"; repeat (3) begin cyc(1, 0, 1); cyc(1, 0, 0); cyc(1, 0, 0); end drain(); take_all(); drain();
    rst(); phase = "Issue table";
    cyc(0, 1, 0); cyc(1, 0, 0, -1, 1); cyc(1, 0, 0, -1, 2); cyc(1, 0, 0, 0); if (mh != 0 || mt != NF) fail("TB error: table");
    cyc(1, 0, 0, -1, 1); cyc(0, 0, 1); cyc(0, 0, 1); take_all(); drain();
    phase = "restore everything"; for (int k = 0; k < 2 * NF + 3; k++) begin cyc(0, 1, 0); take_all(); cyc(1, 0, k[0], 0 ); drain(); cyc(1, 0, 0); drain(); end
    phase = "restore and free together";
    for (int k = 0; k < 4 * NF; k++) begin
      cyc(1, 0, 0); cyc(k[0], 1, 0); repeat ($urandom_range(NF)) cyc(1, 0, 0);
      cyc(1, 0, 1, 1 + int'(rob[1].br == 0)); idle(int'(k[1])); drain();
    end
    phase = "random";
    for (int k = 0; k < 60; k++) begin
      int pa, pc, pb, pr; pa = $urandom_range(100, 20); pc = $urandom_range(100, 10); pb = $urandom_range(40, 5); pr = $urandom_range(30, 3);
      repeat (300) begin
        int q [$], r; r = -1; q.delete(); foreach (rob[i]) if (rob[i].br) q.push_back(i);
        if (q.size() > 0 && $urandom_range(99) < pr) r = q[$urandom_range(q.size() - 1)];
        cyc($urandom_range(99) < pa, $urandom_range(99) < pb && rob.size() < 4 * NF, $urandom_range(99) < pc, r);
      end
      if (k % 6 == 5) rst(); else if (k % 6 == 2) begin take_all(); drain(); take_all(); drain(); end
    end
    if (nboth == 0 || nempty == 0 || nblocked == 0 || nfullrest == 0) fail("TB error: a required case never happened");
    $display("day58 P=%0d A=%0d alloc=%0d free=%0d restore=%0d restore+free=%0d empty=%0d blocked=%0d errors=%0d", NUM_PREG, NUM_AREG, nalloc, nfree, nrest, nboth, nempty, nblocked, errs);
    if (errs == 0) $display("RESULT PASS"); else $display("RESULT FAIL");
    $finish;
  end
endmodule
