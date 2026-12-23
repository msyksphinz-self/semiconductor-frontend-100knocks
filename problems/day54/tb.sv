`timescale 1ns/1ps
// Self-checking TB for Day54, written from the Issue spec.
//  push_ready : must equal (stored entries < DEPTH) in every cycle, whatever pop_ready is
//  pop_valid  : must be 1 when the oldest entry was pushed 2 or more cycles ago (so no bubble while
//               2+ entries are stored); may be 1 earlier; must be 0 when there is nothing to show
//  pop_data   : oldest entry, held until accepted
// push_ready is not checked while rst_n=0. The use of one sram_1r1w is checked by reading the RTL.
module tb #(parameter int unsigned WIDTH = 32, parameter int unsigned DEPTH = 16);
  logic clk = 0, rst_n = 1, push_valid = 0, push_ready, pop_valid, pop_ready = 0;
  logic [WIDTH-1:0] push_data = '0, pop_data;
  sram_fifo #(.WIDTH(WIDTH), .DEPTH(DEPTH)) dut (.*);

  bit run_clk = 0, checking = 0;
  always #5 if (run_clk) clk = ~clk;
  int errs = 0, cyc = 0, npush = 0, npop = 0, full_hits = 0, empty_hits = 0;
  string phase = "reset";
  task automatic fail(string s);
    errs++;
    if (errs <= 8) $display("FAIL t=%0t [%s] %s (stored=%0d push v/r=%b/%b pop v/r=%b/%b pop_data=%h)",
                            $time, phase, s, q.size(), push_valid, push_ready, pop_valid, pop_ready, pop_data);
    if (errs >= 30) begin $display("RESULT FAIL (stopped after 30 errors)"); $finish; end
  endtask

  logic [WIDTH-1:0] q[$];
  int               at[$];             // cycle in which each entry was pushed
  bit               held = 0;          // last cycle: pop_valid=1 and pop_ready=0
  logic [WIDTH-1:0] held_data;

  always @(posedge clk) if (checking && rst_n) begin
    bit push, pop;
    if (push_ready !== (q.size() < DEPTH)) fail($sformatf("push_ready expected %b", q.size() < DEPTH));
    if (q.size() == DEPTH) full_hits++;
    if (q.size() == 0) empty_hits++;
    push = push_valid && push_ready; pop = pop_valid && pop_ready;
    if (pop_valid === 1'bx) fail("pop_valid is x");
    if (q.size() != 0) begin
      if (cyc - at[0] >= 2 && pop_valid !== 1'b1) fail($sformatf("pop_valid=0 although the head was pushed %0d cycles ago", cyc - at[0]));
      if (pop_valid && pop_data !== q[0]) fail($sformatf("pop_data expected %h", q[0]));
    end else if (pop_valid) begin
      if (!push)                       fail("pop_valid=1 while empty");
      else if (pop_data !== push_data) fail("pass-through data is wrong");
    end
    if (held && !pop_valid)                         fail("pop_valid dropped before pop_ready");
    if (held && pop_valid && pop_data !== held_data) fail("pop_data changed while waiting");
    held = pop_valid && !pop_ready; held_data = pop_data;
    if (push) begin q.push_back(push_data); at.push_back(cyc); npush++; end
    if (pop && q.size() != 0) begin void'(q.pop_front()); void'(at.pop_front()); npop++; end
    cyc++;
  end

  task automatic step(bit pv, bit pr);  // drive one cycle
    push_valid = pv; pop_ready = pr; push_data = WIDTH'({$urandom, $urandom, $urandom, $urandom});
    @(negedge clk);
  endtask
  task automatic drain(); repeat (DEPTH + 6) step(0, 1); if (q.size() != 0) fail("entries left after draining"); endtask
  task automatic rnd(string nm, int n, int pp, int po);   // percentages
    phase = nm; repeat (n) step($urandom_range(99) < pp, $urandom_range(99) < po);
  endtask
  task automatic reset_now();
    #2 rst_n = 0; #1 if (pop_valid !== 1'b0) fail("pop_valid not 0 right after async reset");
    q.delete(); at.delete(); held = 0;
    step(1, 1); if (pop_valid !== 1'b0) fail("pop_valid not 0 during reset");
    push_valid = 0; rst_n = 1;
  endtask

  initial begin
    int p0;
    #2 rst_n = 0; #2 if (pop_valid !== 1'b0) fail("pop_valid after async reset with no clock");
    run_clk = 1; repeat (3) @(negedge clk);
    rst_n = 1; checking = 1;
    phase = "after reset"; step(0, 0); step(0, 1);
    phase = "single push"; repeat (4) begin step(1, 1); repeat (5) step(0, 1); end
    phase = "single push, late pop"; repeat (3) begin step(1, 0); repeat (5) step(0, 0); drain(); end
    phase = "fill past DEPTH"; repeat (DEPTH + 5) step(1, 0);
    if (q.size() != DEPTH) fail("did not hold exactly DEPTH entries");
    phase = "push and pop while full"; repeat (3 * DEPTH) step(1, 1);
    phase = "drain"; drain();
    phase = "streaming"; repeat (4) step(1, 1); p0 = npop;
    repeat (5 * DEPTH) step(1, 1);
    if (npop - p0 != 5 * DEPTH) fail($sformatf("streaming: %0d pops in %0d cycles", npop - p0, 5 * DEPTH));
    drain();
    phase = "streaming with 2 stored"; step(1, 0); step(1, 0); repeat (4 * DEPTH) step(1, 1); drain();
    phase = "pop_ready toggles"; for (int i = 0; i < 8 * DEPTH; i++) step(1, i[0]); drain();
    phase = "long stall"; repeat (3) step(1, 0); repeat (40) step(0, 0); drain();
    for (int k = 0; k < 20; k++) begin
      rnd("random 50/50", 500, 50, 50); rnd("near full", 300, 95, 45); rnd("near empty", 300, 45, 95);
      rnd("busy", 300, 90, 90); rnd("sparse", 200, 15, 80);
    end
    for (int k = 0; k < 40; k++) begin rnd("random then reset", $urandom_range(60, 5), 80, 40); reset_now(); step(0, 1); end
    phase = "final drain"; drain();
    if (full_hits == 0 || empty_hits == 0) fail("full or empty was never reached");
    $display("day54 W=%0d D=%0d push=%0d pop=%0d full=%0d empty=%0d errors=%0d", WIDTH, DEPTH, npush, npop, full_hits, empty_hits, errs);
    if (errs == 0) $display("RESULT PASS"); else $display("RESULT FAIL");
    $finish;
  end
endmodule
