`timescale 1ns/1ps
// Self-checking TB for Day53, written from the Issue spec and its decisions (2026-12-18).
// A cycle model is compared with pwm / period_tick in every cycle, also during reset.
// Whether pwm / period_tick come directly from FFs is checked by reading the RTL.
module tb;
  logic       clk = 0, rst_n = 1, enable = 0, cfg_valid = 0;
  logic [7:0] cfg_prescale = '0, cfg_period = '0, cfg_duty = '0;
  logic       pwm, period_tick;

  pwm_prescaler dut (.*);

  bit run_clk = 0, checking = 0;
  always #5 if (run_clk) clk = ~clk;

  int errs = 0, checks = 0, periods = 0;
  string phase = "reset";

  // ---------------- cycle model ----------------
  typedef struct packed { logic [7:0] ps, pe, du; } cfg_t;
  cfg_t shadow = '0, act = '0;
  bit   running = 0;
  int   pos = 0;                       // cycle index from the start of the period

  function automatic int  last_pos();  return (int'(act.ps) + 1) * (int'(act.pe) + 1) - 1; endfunction
  function automatic bit  e_pwm();     return running && (pos / (int'(act.ps) + 1) < int'(act.du)); endfunction
  function automatic bit  e_tick();    return running && (pos == last_pos()); endfunction

  task automatic compare(string where);
    checks++;
    if (pwm !== e_pwm() || period_tick !== e_tick()) begin
      errs++;
      if (errs <= 8)
        $display("FAIL t=%0t [%s] %s: pwm=%b tick=%b expected pwm=%b tick=%b (run=%b pos=%0d/%0d ps=%0d pe=%0d du=%0d)",
                 $time, phase, where, pwm, period_tick, e_pwm(), e_tick(), running, pos, last_pos(), act.ps, act.pe, act.du);
      if (errs >= 30) begin $display("RESULT FAIL (stopped after 30 errors)"); $finish; end
    end
  endtask

  always @(posedge clk) if (checking) begin
    cfg_t nw;
    compare("before edge");
    if (rst_n) begin
      nw = cfg_valid ? cfg_t'{cfg_prescale, cfg_period, cfg_duty} : shadow;
      if (!enable)                     begin running = 0; pos = 0; act = nw; end
      else if (!running)               begin running = 1; pos = 0; act = nw; end
      else if (pos == last_pos())      begin pos = 0; act = nw; periods++; end
      else                             pos++;
      shadow = nw;
    end
    #1 compare("after edge");
  end

  // ---------------- stimulus (negedge) ----------------
  task automatic tick(int n = 1); repeat (n) @(negedge clk); endtask
  task automatic set_cfg(int ps, int pe, int du);
    cfg_valid = 1; cfg_prescale = 8'(ps); cfg_period = 8'(pe); cfg_duty = 8'(du);
    tick();
    cfg_valid = 0; cfg_prescale = $urandom; cfg_period = $urandom; cfg_duty = $urandom;
  endtask
  task automatic run_cfg(string nm, int ps, int pe, int du, int nper);
    phase = nm;
    enable = 0; tick(2);
    set_cfg(ps, pe, du);
    enable = 1;
    tick(nper * (ps + 1) * (pe + 1) + 3);
  endtask
  task automatic to_last_cycle();       // the negedge inside the last cycle of a period
    int g = 0;
    while (!e_tick() && g < 200000) begin tick(); g++; end
  endtask
  task automatic do_reset(int n);
    #2 rst_n = 0;
    running = 0; pos = 0; shadow = '0; act = '0;
    #1 compare("async reset");
    tick(n);
    rst_n = 1;
  endtask

  initial begin
    #2 rst_n = 0;
    #2 compare("reset with no clock");
    run_clk = 1; checking = 1;
    tick(3); rst_n = 1;
    phase = "disabled"; tick(5);

    run_cfg("table 1/3/2", 1, 3, 2, 4);
    run_cfg("duty=0",        1, 3, 0, 3);
    run_cfg("duty=period",   1, 3, 3, 3);
    run_cfg("duty=period+1", 1, 3, 4, 3);
    run_cfg("duty=255",      1, 3, 255, 3);
    run_cfg("prescale=0",    0, 3, 2, 4);
    run_cfg("period=0 duty=0", 2, 0, 0, 4);
    run_cfg("period=0 duty=1", 2, 0, 1, 4);
    run_cfg("all zero, duty=1", 0, 0, 1, 6);
    run_cfg("prescale=255",  255, 2, 1, 2);
    run_cfg("period=255",    0, 255, 128, 2);
    run_cfg("period=255 duty=255", 0, 255, 255, 2);
    run_cfg("all max",       255, 255, 255, 1);

    // change in the middle of a period
    for (int k = 0; k < 8; k++) begin
      run_cfg("mid-period change", 1, 3, 2, 1);
      tick(k); set_cfg(0, 5, 1 + k % 5); tick(30);
    end
    // cfg_valid in the last cycle of a period, and one cycle before / after
    for (int d = -1; d <= 1; d++) begin
      run_cfg("cfg_valid near the last cycle", 1, 3, 2, 2);
      to_last_cycle();
      if (d == -1) begin tick(); tick(6); end
      if (d == 1) tick();
      set_cfg(0, 4, 3); tick(40);
    end
    // cfg_valid at the same posedge as enable 0 -> 1
    phase = "cfg_valid with enable rise"; enable = 0; tick(3);
    enable = 1; set_cfg(1, 2, 1); tick(30);
    // enable = 0 in every position of a period
    for (int k = 0; k < 10; k++) begin
      run_cfg("enable drop", 1, 3, 2, 1);
      tick(k); enable = 0; tick(1 + k % 3); enable = 1; tick(20);
    end
    // reset while running; enable stays 1 through the reset release
    for (int k = 0; k < 10; k++) begin
      run_cfg("reset while running", 1, 3, 3, 1);
      tick(k); do_reset(2); tick(6); set_cfg(1, 2, 2); tick(20);
    end
    // random
    phase = "random"; enable = 1;
    for (int k = 0; k < 60000; k++) begin
      cfg_valid    = ($urandom_range(9) == 0);
      cfg_prescale = $urandom_range(3);
      cfg_period   = $urandom_range(6);
      cfg_duty     = $urandom_range(9) == 0 ? 8'd255 : 8'($urandom_range(8));
      if ($urandom_range(99) == 0) enable = ~enable;
      if (!enable && $urandom_range(3) == 0) enable = 1;
      if ($urandom_range(1999) == 0) do_reset(1); else tick();
    end

    $display("day53 checks=%0d periods=%0d errors=%0d", checks, periods, errs);
    if (errs == 0) $display("RESULT PASS"); else $display("RESULT FAIL");
    $finish;
  end
endmodule
