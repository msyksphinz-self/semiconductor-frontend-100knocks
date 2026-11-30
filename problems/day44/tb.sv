`timescale 1ns/1ps
// Self-checking TB for Day44, written from the Issue spec.
// - A cycle-accurate model checks tx_ready and txd on every cycle.
// - An independent UART receiver model rebuilds the bytes from txd alone.
module tb #(parameter int unsigned CLKS_PER_BIT = 16);
  localparam int unsigned CPB = CLKS_PER_BIT;
  localparam int unsigned FRAME = 10 * CPB;

  logic       clk = 0, rst_n = 1, tx_valid = 0, tx_ready, txd;
  logic [7:0] tx_data = 8'h00;

  uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) dut (.*);

  bit run_clk = 0;
  always #5 if (run_clk) clk = ~clk;

  int errs = 0;
  longint cycles = 0;
  int sent = 0, received = 0, aborted = 0;

  task automatic fail(string s);
    errs++;
    if (errs <= 10) $display("FAIL CPB=%0d t=%0t %s tx_ready=%b txd=%b", CPB, $time, s, tx_ready, txd);
    if (errs >= 20) begin $display("RESULT FAIL (stopped after 20 errors)"); $finish; end
  endtask

  // ---------------- cycle-accurate reference model ----------------
  bit        m_idle = 1;
  int        m_cnt = 0;
  bit [9:0]  m_bits;                 // {stop, d7..d0, start}
  logic [7:0] q[$];                  // accepted bytes not yet received
  bit        fire = 0;

  function automatic bit m_txd();
    return m_idle ? 1'b1 : m_bits[m_cnt / CPB];
  endfunction

  always @(posedge clk) if (rst_n) begin
    cycles++;
    // outputs of the cycle that just ended
    if (tx_ready !== m_idle) fail($sformatf("tx_ready (expected %0b, frame cycle %0d)", m_idle, m_cnt));
    if (txd !== m_txd())     fail($sformatf("txd (expected %0b, frame cycle %0d)", m_txd(), m_cnt));
    fire = tx_valid && m_idle;
    if (fire) begin
      m_bits = {1'b1, tx_data, 1'b0};
      m_cnt  = 0;
      m_idle = 0;
      q.push_back(tx_data);
      sent++;
    end else if (!m_idle) begin
      m_cnt++;
      if (m_cnt == FRAME) m_idle = 1;
    end
  end

  // ---------------- independent UART receiver (uses txd only) ----------------
  bit        r_busy = 0;
  int        r_pos = 0;
  bit [7:0]  r_byte;

  always @(posedge clk) if (rst_n) begin
    if (!r_busy) begin
      if (txd === 1'b0) begin r_busy = 1; r_pos = 0; end
    end else begin
      r_pos++;
      if (r_pos == CPB / 2 && txd !== 1'b0) fail("receiver: start bit not low at its center");
      for (int i = 0; i < 8; i++)
        if (r_pos == CPB * (i + 1) + CPB / 2) r_byte[i] = txd;
      if (r_pos == 9 * CPB + CPB / 2) begin
        if (txd !== 1'b1) fail("receiver: stop bit not high");
        if (q.size() == 0) fail("receiver: byte with nothing sent");
        else begin
          logic [7:0] exp = q.pop_front();
          if (r_byte !== exp) fail($sformatf("receiver: got %h expected %h", r_byte, exp));
        end
        received++;
        r_busy = 0;
      end
    end
  end

  // ---------------- drivers (change at negedge) ----------------
  int mode = 0;          // 0: continuous valid, 1: random valid
  int to_send = 0;
  logic [7:0] pat[$];

  always @(negedge clk) if (rst_n && run_clk) begin
    if (!tx_valid || fire) begin
      tx_valid = (to_send > 0) && (mode == 0 || $urandom_range(3) == 0);
      if (tx_valid) begin
        tx_data = (pat.size() != 0) ? pat.pop_front() : 8'($urandom);
        to_send--;
      end else begin
        tx_data = 8'($urandom);
      end
    end
    // a value that was accepted at the last edge is changed right away (test 5)
    if (fire && !tx_valid) tx_data = ~tx_data;
  end

  task automatic wait_idle();
    int guard = 0;
    while ((to_send > 0 || tx_valid || !m_idle || r_busy) && guard < (sent + 50) * (FRAME + 50)) begin
      @(posedge clk);
      guard++;
    end
    if (!m_idle || r_busy) fail("timeout waiting for idle");
    repeat (2 * CPB) @(posedge clk);
  endtask

  task automatic async_reset_mid_frame();
    // wait until the frame is somewhere in the middle, then reset between clock edges
    int wait_c = $urandom_range(FRAME - 2, CPB);
    while (m_idle) @(posedge clk);
    repeat (wait_c) @(posedge clk);
    #3;
    rst_n = 0;
    #1;
    if (txd !== 1'b1)      fail("txd not 1 right after async reset");
    if (tx_ready !== 1'b1) fail("tx_ready not 1 right after async reset");
    // model and receiver forget the frame that was cut
    if (q.size() != 0) begin void'(q.pop_front()); aborted++; end
    m_idle = 1; m_cnt = 0; r_busy = 0;
    tx_valid = 0;
    repeat (3) @(posedge clk);
    #1;
    if (txd !== 1'b1 || tx_ready !== 1'b1) fail("outputs during reset");
    @(negedge clk);
    rst_n = 1;
  endtask

  initial begin
    int nrand = (CPB > 100) ? 6 : 200;
    // 1. reset with no clock edge
    #2 rst_n = 0;
    #2;
    if (txd !== 1'b1 || tx_ready !== 1'b1) fail("outputs after async reset with no clock");
    run_clk = 1;
    repeat (3) @(posedge clk);
    @(negedge clk);
    rst_n = 1;

    // 2-3, 5, 7: fixed patterns back to back (A5 first: the table in the Issue when CPB=4)
    pat = '{8'hA5, 8'h00, 8'hFF, 8'h55, 8'hAA};
    mode = 0; to_send = 5;
    wait_idle();
    // 6, 7: continuous valid with random data (valid is held during each frame)
    mode = 0; to_send = nrand;
    wait_idle();
    // random gaps
    mode = 1; to_send = nrand;
    wait_idle();
    // 8: reset in the middle of a frame, then keep going
    repeat ((CPB > 100) ? 2 : 10) begin
      mode = 0; to_send = 3;
      async_reset_mid_frame();
      to_send = 0;
      wait_idle();
      mode = 0; to_send = 2;
      wait_idle();
    end

    if (received + aborted != sent) fail($sformatf("sent %0d, received %0d, aborted %0d", sent, received, aborted));
    if (q.size() != 0) fail("bytes left unreceived");
    $display("day44 CPB=%0d sent=%0d received=%0d aborted=%0d cycles=%0d errors=%0d",
             CPB, sent, received, aborted, cycles, errs);
    if (errs == 0) $display("RESULT PASS"); else $display("RESULT FAIL");
    $finish;
  end
endmodule
