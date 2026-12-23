`timescale 1ns/1ps
// Self-checking TB for Day55, written from the Issue spec.
// Write-first reference memory. rdata is compared after every posedge and again just before the next one,
// so a value that depends on the current inputs is also caught.
// Not checked: rdata before the first read after reset, and data of never-written addresses.
// No access is made while rst_n=0. Reset of the control FF and the SRAM instance are checked by reading the RTL.
module tb #(parameter int unsigned WIDTH = 32, parameter int unsigned DEPTH = 16);
  localparam int AW = $clog2(DEPTH);
  logic clk = 0, rst_n = 1, we = 0, re = 0;
  logic [AW-1:0] waddr = '0, raddr = '0;
  logic [WIDTH-1:0] wdata = '0, rdata;
  sram_rdw_bypass #(.WIDTH(WIDTH), .DEPTH(DEPTH)) dut (.*);
  always #5 clk = ~clk;

  logic [WIDTH-1:0] mem [DEPTH];
  bit               known [DEPTH];
  logic [WIDTH-1:0] exp_d;
  bit               exp_ok = 0;
  int errs = 0, reads = 0, hits = 0, holds = 0;
  string phase = "";

  task automatic cmp(string w);
    if (exp_ok && rdata !== exp_d) begin
      errs++;
      if (errs <= 8) $display("FAIL t=%0t [%s] %s: rdata=%h expected %h", $time, phase, w, rdata, exp_d);
      if (errs >= 30) begin $display("RESULT FAIL (stopped after 30 errors)"); $finish; end
    end
  endtask
  always @(posedge clk) begin
    cmp("before the next edge");
    if (rst_n) begin
      if (we) begin mem[waddr] = wdata; known[waddr] = 1; end    // write-first
      if (re) begin
        exp_d = mem[raddr]; exp_ok = known[raddr]; reads++;
        if (we && waddr == raddr) hits++;
      end else if (exp_ok) holds++;
    end
    #1 cmp("after the edge");
  end

  function automatic logic [WIDTH-1:0] rd(); return WIDTH'({$urandom, $urandom, $urandom, $urandom}); endfunction
  task automatic op(bit w, int wa, logic [WIDTH-1:0] d, bit r, int ra);
    we = w; waddr = AW'(wa); wdata = d; re = r; raddr = AW'(ra); @(negedge clk);
  endtask
  task automatic idle(int n); repeat (n) op(0, $urandom, rd(), 0, $urandom); endtask
  task automatic reset_now();
    we = 0; re = 0; #2 rst_n = 0; exp_ok = 0; repeat (2) @(negedge clk); rst_n = 1;
  endtask

  initial begin
    logic [WIDTH-1:0] a, b, c;
    int x, y;
    reset_now(); @(negedge clk);
    phase = "fill"; for (int i = 0; i < DEPTH; i++) op(1, i, rd(), 0, i);
    // the Issue's table (addresses are folded into DEPTH)
    phase = "table"; x = 3 % DEPTH; y = (DEPTH > 5) ? 5 : (x ^ 1); b = rd(); c = rd();
    op(0, 0, rd(), 1, x); op(1, x, b, 1, x); op(1, x, c, 0, x); op(0, 0, rd(), 1, x); op(1, y, rd(), 1, x); op(0, 0, rd(), 0, 0);
    phase = "bypass every address"; for (int i = 0; i < DEPTH; i++) begin op(1, i, rd(), 1, i); idle(2); op(0, i, rd(), 1, i); end
    phase = "different address"; for (int i = 0; i < DEPTH; i++) for (int j = 0; j < DEPTH; j++) if (i != j) op(1, i, rd(), 1, j);
    phase = "hold a bypassed value"; for (int i = 0; i < DEPTH; i++) begin
      op(1, i, rd(), 1, i); op(1, i, rd(), 0, i); op(1, i ^ 1, rd(), 0, i); idle(3); op(1, i, rd(), 0, i); op(0, 0, rd(), 1, i); end
    phase = "hold a normal value"; for (int i = 0; i < DEPTH; i++) begin op(0, i, rd(), 1, i); op(1, i, rd(), 0, i); idle(2); end
    phase = "we=0 with equal address"; for (int i = 0; i < DEPTH; i++) op(0, i, rd(), 1, i);
    phase = "bypass back to back"; repeat (20) op(1, x, rd(), 1, x);
    phase = "random"; repeat (20000) op($urandom_range(1), $urandom, rd(), $urandom_range(2) != 0, $urandom);
    phase = "random, few addresses"; repeat (10000) op($urandom_range(3) != 0, $urandom_range(1), rd(), $urandom_range(1), $urandom_range(1));
    for (int k = 0; k < 40; k++) begin
      phase = "reset"; op(1, x, rd(), 1, x); if (k[0]) op(1, x, rd(), 0, x);
      reset_now(); op(0, x, rd(), 1, x); idle(1); op(1, x, rd(), 1, x); idle(1);
    end
    $display("day55 W=%0d D=%0d reads=%0d bypass=%0d holds=%0d errors=%0d", WIDTH, DEPTH, reads, hits, holds, errs);
    if (errs == 0) $display("RESULT PASS"); else $display("RESULT FAIL");
    $finish;
  end
endmodule
