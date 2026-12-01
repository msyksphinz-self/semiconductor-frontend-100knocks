`timescale 1ns/1ps
// Self-checking TB for Day45, written from the Issue spec.
// The line is driven in real time by a model transmitter that is not tied to clk.
// A scoreboard expects, for every frame sent, exactly one event in order:
//   good frame -> new data loaded into rx_data/rx_valid, or an overrun pulse
//   bad frame (stop=0) -> a frame_error pulse
// Decision made with the user: if the previous data is accepted (rx_valid && rx_ready)
// in the same cycle as the new frame completes, the new data is taken and overrun stays 0.
module tb #(parameter int unsigned CLKS_PER_TICK = 54);
  localparam int unsigned CPT = CLKS_PER_TICK;
  localparam real CLK_NS = 10.0;
  localparam real BIT_NS = 16.0 * CPT * CLK_NS;

  logic       clk = 0, rst_n = 1, rxd = 1, rx_valid, rx_ready = 0, frame_error, overrun;
  logic [7:0] rx_data;

  uart_rx #(.CLKS_PER_TICK(CLKS_PER_TICK)) dut (.*);

  bit run_clk = 0, checking = 0;
  always #(CLK_NS / 2) if (run_clk) clk = ~clk;

  int errs = 0;
  task automatic fail(string s);
    errs++;
    if (errs <= 10) $display("FAIL CPT=%0d t=%0t %s rx_valid=%b rx_ready=%b rx_data=%h fe=%b ovr=%b",
                             CPT, $time, s, rx_valid, rx_ready, rx_data, frame_error, overrun);
    if (errs >= 20) begin $display("RESULT FAIL (stopped after 20 errors)"); $finish; end
  endtask

  // ---------------- scoreboard ----------------
  typedef struct { bit good; logic [7:0] data; } frame_t;
  frame_t exp_q[$];
  int n_sent = 0, n_loaded = 0, n_delivered = 0, n_overrun = 0, n_fe = 0;
  int exp_overrun = -1;   // used by directed tests: expected number of overruns so far, -1 = don't care

  // previous-cycle samples
  bit p_valid = 0, p_ready = 0, p_fe = 0, p_ovr = 0;
  logic [7:0] p_data = '0;
  longint edges = 0;

  always @(posedge clk) if (checking) begin
    edges++;
    // pulses are one cycle wide
    if (frame_error && p_fe) fail("frame_error longer than one cycle");
    if (overrun && p_ovr)    fail("overrun longer than one cycle");
    // hold while not accepted
    if (p_valid && !p_ready) begin
      if (!rx_valid) fail("rx_valid dropped without rx_ready");
      else if (rx_data !== p_data) fail("rx_data changed while waiting for rx_ready");
    end
    // after a handshake rx_valid falls unless new data was loaded at that edge
    if ((rx_valid && !p_valid) || (rx_valid && p_valid && p_ready)) begin
      n_loaded++;
      if (exp_q.size() == 0) fail("data loaded with no frame sent");
      else begin
        frame_t f = exp_q.pop_front();
        if (!f.good) fail($sformatf("data loaded for a frame with stop=0 (expected frame_error)"));
        else if (rx_data !== f.data) fail($sformatf("rx_data %h expected %h", rx_data, f.data));
      end
    end
    if (overrun) begin
      n_overrun++;
      if (!(p_valid || rx_valid)) fail("overrun while no data was pending");
      if (exp_q.size() == 0) fail("overrun with no frame sent");
      else begin
        frame_t f = exp_q.pop_front();
        if (!f.good) fail("overrun for a frame with stop=0 (expected frame_error)");
      end
    end
    if (frame_error) begin
      n_fe++;
      if (exp_q.size() == 0) fail("frame_error with no frame sent");
      else begin
        frame_t f = exp_q.pop_front();
        if (f.good) fail($sformatf("frame_error for a good frame (data %h)", f.data));
      end
    end
    if (rx_valid && rx_ready) n_delivered++;
    p_valid = rx_valid; p_ready = rx_ready; p_data = rx_data; p_fe = frame_error; p_ovr = overrun;
  end

  // ---------------- rx_ready driver ----------------
  int rmode = 0;   // 0: always 1, 1: random, 2: always 0, 3: manual
  always @(negedge clk) if (run_clk) begin
    case (rmode)
      0: rx_ready = 1;
      1: rx_ready = $urandom_range(1);
      2: rx_ready = 0;
      default: ;
    endcase
  end

  // ---------------- line driver (transmitter model) ----------------
  task automatic send_frame(logic [7:0] d, bit stop_bit = 1, real err = 0.0);
    real tb = BIT_NS * (1.0 + err);
    frame_t f;
    f.good = stop_bit; f.data = d;
    exp_q.push_back(f);
    n_sent++;
    rxd = 0; #(tb);
    for (int i = 0; i < 8; i++) begin rxd = d[i]; #(tb); end
    rxd = stop_bit; #(tb);
    rxd = 1;
  endtask

  task automatic idle_bits(real n);
    rxd = 1; #(BIT_NS * n);
  endtask

  task automatic wait_quiet();   // let the last event come out
    #(BIT_NS * 2);
  endtask

  real rerr;
  task automatic rand_err();
    rerr = (real'($urandom_range(400)) - 200.0) / 10000.0;   // -2% .. +2%
  endtask

  // ---------------- directed: accept and completion in the same cycle ----------------
  // Send a frame with a fixed alignment to clk and return the edge count at which rx_valid is first seen.
  longint cal_edge;   // signed: target = s + cal_edge - 1 + shift with shift < 0

  task automatic directed_same_cycle(int shift);
    // shift: 0 = handshake at the completion edge, +1 = one edge later, -1 = one edge earlier
    longint s, target;
    int ovr0;
    rmode = 3; rx_ready = 0;
    // calibration: empty receiver, measure the edge where the new data appears
    wait_quiet();
    if (rx_valid) begin rx_ready = 1; @(negedge clk); rx_ready = 0; end
    @(posedge clk); #2.3;            // fixed alignment to clk
    s = edges;
    fork
      send_frame(8'h3C);
      begin
        while (!rx_valid) @(posedge clk);
        cal_edge = edges - s;        // rx_valid first seen this many edges after the start
      end
    join
    wait_quiet();
    // now: data A is pending (rx_valid=1, rx_ready=0); send B with the same alignment
    ovr0 = n_overrun;
    @(posedge clk); #2.3;            // same alignment as the calibration frame
    s = edges;
    fork
      send_frame(8'hC3);
      begin
        // the completion edge is cal_edge-1 edges after s; make the handshake happen at edge + shift
        target = s + cal_edge - 1 + shift;
        while (edges < target - 1) @(posedge clk);
        @(negedge clk); rx_ready = 1;
        @(negedge clk); rx_ready = 0;
      end
    join
    wait_quiet();
    if (shift >= 1) begin
      if (n_overrun != ovr0 + 1) fail($sformatf("directed shift=%0d: expected one overrun", shift));
    end else begin
      if (n_overrun != ovr0) fail($sformatf("directed shift=%0d: expected no overrun (slot freed in time)", shift));
    end
    // drain
    rx_ready = 1; @(negedge clk); @(negedge clk); rx_ready = 0;
    wait_quiet();
  endtask

  initial begin
    int nrand = 300;
    // 1. reset with no clock edge
    #3 rst_n = 0;
    #3;
    if (rx_valid !== 1'b0 || frame_error !== 1'b0 || overrun !== 1'b0) fail("outputs after async reset");
    run_clk = 1;
    repeat (4) @(posedge clk);
    @(negedge clk); rst_n = 1;
    repeat (4) @(posedge clk);
    if (rx_valid !== 1'b0 || frame_error !== 1'b0 || overrun !== 1'b0) fail("outputs after reset release");
    checking = 1;
    idle_bits(2.3);

    // 2-3. all 256 values, back to back, nominal baud
    rmode = 0;
    for (int v = 0; v < 256; v++) send_frame(8'(v));
    idle_bits(3);

    // 7. +-2% baud, back to back
    for (int i = 0; i < 60; i++) send_frame(8'($urandom), 1, 0.02);
    idle_bits(3);
    for (int i = 0; i < 60; i++) send_frame(8'($urandom), 1, -0.02);
    idle_bits(3);

    // 4. glitches shorter than tick 8 must not start a frame
    for (int i = 0; i < 40; i++) begin
      int len = $urandom_range((8 * CPT > 5) ? 8 * CPT - 4 : 1, 1);
      @(posedge clk); #($urandom_range(9) + 0.37);
      rxd = 0; #(CLK_NS * len);
      rxd = 1;
      idle_bits(1.5);
    end
    send_frame(8'h5A);
    idle_bits(2);

    // 5. framing error, then break (line held 0) must not start again
    send_frame(8'hE7, 0);
    idle_bits(2);
    send_frame(8'h81, 0);
    rxd = 0; #(BIT_NS * 30);      // break
    idle_bits(1.2);
    send_frame(8'h18);
    idle_bits(2);

    // 6. overrun: keep rx_ready=0 over several frames
    rmode = 2;
    for (int i = 0; i < 4; i++) send_frame(8'($urandom));
    idle_bits(2);
    rmode = 0;
    wait_quiet();

    // 8. random everything: rx_ready, baud error, gaps, bad frames, glitches
    rmode = 1;
    for (int i = 0; i < nrand; i++) begin
      int kind = $urandom_range(9);
      rand_err();
      if (kind == 0) begin
        send_frame(8'($urandom), 0, rerr);
        idle_bits(1.5 + $urandom_range(10) / 10.0);
      end else if (kind == 1) begin
        rxd = 0; #(CLK_NS * $urandom_range((8 * CPT > 5) ? 8 * CPT - 4 : 1, 1));
        idle_bits(1.5);
      end else begin
        send_frame(8'($urandom), 1, rerr);
        if ($urandom_range(2) == 0) idle_bits($urandom_range(20) / 10.0);
      end
      if (i % 50 == 49) begin rmode = 2; idle_bits(0.3); rmode = 1; end
    end
    idle_bits(2);
    rmode = 0;
    wait_quiet();

    // same-cycle boundary for overrun (decision with the user)
    directed_same_cycle(-1);
    directed_same_cycle(0);
    directed_same_cycle(1);
    rmode = 0;
    wait_quiet();

    if (exp_q.size() != 0) fail($sformatf("%0d frame(s) produced no event", exp_q.size()));
    if (rx_valid) fail("rx_valid still 1 at the end with rx_ready=1");
    $display("day45 CPT=%0d sent=%0d loaded=%0d delivered=%0d overrun=%0d frame_error=%0d errors=%0d",
             CPT, n_sent, n_loaded, n_delivered, n_overrun, n_fe, errs);
    if (n_overrun == 0 || n_fe < 3) fail("overrun / frame_error cases did not occur");
    if (errs == 0) $display("RESULT PASS"); else $display("RESULT FAIL");
    $finish;
  end
endmodule
