`timescale 1ns/1ps
// Self-checking TB for Day46, written from the Issue spec.
// - A cycle-accurate model (the Issue's table) checks cs_n, sclk, mosi, start_ready, rx_valid, rx_data.
// - An independent SPI slave model drives MISO on falling SCLK edges and samples MOSI on rising edges.
// Decision made with the user: during reset sclk may be a constant (0); from the first clock after
// reset release it must be the idle value (= mode3). So sclk is checked during reset only in mode 0.
module tb #(
  parameter int unsigned CLK_DIV = 4,
  parameter int unsigned FULL    = 1      // 1: all 256 x 256 pairs in both modes
);
  localparam int unsigned T = CLK_DIV;
  localparam int unsigned LEN = 17 * T;   // t = 0 .. 17T-1 busy, t = 17T idle with rx_valid

  logic       clk = 0, rst_n = 1, mode3 = 0, start_valid = 0, start_ready, rx_valid;
  logic [7:0] tx_data = 8'h00, rx_data;
  logic       sclk, mosi, miso = 0, cs_n;

  spi_master #(.CLK_DIV(CLK_DIV)) dut (.*);

  bit run_clk = 0, checking = 0;
  always #5 if (run_clk) clk = ~clk;

  int errs = 0;
  task automatic fail(string s);
    errs++;
    if (errs <= 10) $display("FAIL T=%0d t=%0t mode3=%b %s cs_n=%b sclk=%b mosi=%b start_ready=%b rx_valid=%b rx_data=%h",
                             T, $time, mode3, s, cs_n, sclk, mosi, start_ready, rx_valid, rx_data);
    if (errs >= 20) begin $display("RESULT FAIL (stopped after 20 errors)"); $finish; end
  endtask

  // ---------------- cycle-accurate model ----------------
  bit        m_busy = 0, m_done = 0, m_mode = 0, fire = 0;
  int        m_t = 0;
  logic [7:0] m_d;
  logic [7:0] rx_exp_q[$], tx_exp_q[$], slave_q[$];
  logic [7:0] m_rx_now, last_rx;
  bit        last_rx_ok = 0;
  int        sclk_grace = 0;
  int        n_xfer = 0, n_done = 0;
  logic [7:0] next_slave = 8'h00;

  function automatic bit exp_sclk(int t, bit md);
    bit s0 = ((t / T) % 2 == 1) && (t < 16 * T);
    return md ? !s0 : s0;
  endfunction
  function automatic bit exp_mosi(int t, bit md, logic [7:0] d);
    int k;
    if (!md) k = t / (2 * T);
    else     k = (t < T) ? 0 : (t - T) / (2 * T);
    if (k > 7) k = 7;
    return d[7 - k];
  endfunction

  always @(posedge clk) if (checking && rst_n) begin
    // outputs of the cycle that just ended
    if (m_busy) begin
      if (cs_n !== 1'b0)        fail($sformatf("cs_n (t=%0d)", m_t));
      if (start_ready !== 1'b0) fail($sformatf("start_ready during transfer (t=%0d)", m_t));
      if (rx_valid !== 1'b0)    fail($sformatf("rx_valid during transfer (t=%0d)", m_t));
      if (sclk !== exp_sclk(m_t, m_mode)) fail($sformatf("sclk (t=%0d, expected %0b)", m_t, exp_sclk(m_t, m_mode)));
      if (mosi !== exp_mosi(m_t, m_mode, m_d)) fail($sformatf("mosi (t=%0d, expected %0b)", m_t, exp_mosi(m_t, m_mode, m_d)));
    end else begin
      if (cs_n !== 1'b1)        fail("cs_n not 1 in idle");
      if (start_ready !== 1'b1) fail("start_ready not 1 in idle");
      if (mosi !== 1'b0)        fail("mosi not 0 in idle");
      if (sclk_grace == 0 && sclk !== mode3) fail("sclk not at idle value");
      if (rx_valid !== m_done)  fail($sformatf("rx_valid (expected %0b)", m_done));
    end
    if (m_done) begin
      if (rx_data !== m_rx_now) fail($sformatf("rx_data %h expected %h", rx_data, m_rx_now));
      last_rx = m_rx_now; last_rx_ok = 1;
      n_done++;
    end else if (last_rx_ok && rx_data !== last_rx) fail("rx_data not held");
    if (sclk_grace > 0) sclk_grace--;

    // next cycle
    fire = !m_busy && start_valid;
    m_done = 0;
    if (fire) begin
      m_busy = 1; m_t = 0; m_d = tx_data; m_mode = mode3;
      tx_exp_q.push_back(tx_data);
      rx_exp_q.push_back(next_slave);
      slave_q.push_back(next_slave);
      n_xfer++;
    end else if (m_busy) begin
      m_t++;
      if (m_t == LEN) begin
        m_busy = 0; m_done = 1;
        m_rx_now = rx_exp_q.pop_front();
        void'(tx_exp_q.pop_front());
      end
    end
  end

  // ---------------- independent SPI slave ----------------
  bit        s_busy = 0, aborting = 0;
  int        s_idx = 0, s_rises = 0;
  logic [7:0] s_tx, s_rx, s_exp_mosi;

  always @(negedge cs_n) if (rst_n) begin
    s_busy = 1; s_rises = 0; s_rx = '0;
    if (slave_q.size() == 0) begin fail("cs_n fell with no transfer accepted"); s_tx = '0; end
    else s_tx = slave_q.pop_front();
    s_exp_mosi = (tx_exp_q.size() != 0) ? tx_exp_q[tx_exp_q.size() - 1] : 'x;
    #1;
    if (!mode3) begin miso = s_tx[7]; s_idx = 6; end   // CPHA=0: first bit ready when CS falls
    else        begin miso = 1'($urandom); s_idx = 7; end   // CPHA=1: first bit on the first edge
  end
  always @(posedge sclk) if (s_busy && !cs_n) begin
    s_rx = {s_rx[6:0], mosi};
    s_rises++;
  end
  always @(negedge sclk) if (s_busy && !cs_n) begin
    #1;
    if (s_busy && !cs_n) begin
      if (s_idx >= 0) begin miso = s_tx[s_idx]; s_idx--; end
      else miso = 1'($urandom);
    end
  end
  always @(posedge cs_n) if (s_busy) begin
    s_busy = 0;
    if (!aborting) begin
      if (s_rises != 8) fail($sformatf("slave saw %0d rising SCLK edges (expected 8)", s_rises));
      if (s_rx !== s_exp_mosi) fail($sformatf("slave received MOSI %h expected %h", s_rx, s_exp_mosi));
    end
    #1 miso = 1'($urandom);
  end

  // ---------------- drivers ----------------
  int dmode = 0;   // 0: continuous, 1: random gaps
  int remaining = 0;
  int sweep = -1;  // >=0: walk all 256x256 pairs
  always @(negedge clk) if (run_clk && rst_n) begin
    if (!start_valid || fire) begin
      start_valid = (remaining > 0) && (dmode == 0 || $urandom_range(2) == 0);
      if (start_valid) begin
        remaining--;
        if (sweep >= 0) begin
          tx_data = sweep[15:8]; next_slave = sweep[7:0];
          sweep++;
        end else begin
          tx_data = 8'($urandom); next_slave = 8'($urandom);
        end
      end else begin
        tx_data = 8'($urandom);
      end
    end
    if (fire && !start_valid) tx_data = ~tx_data;   // change right after acceptance
  end

  task automatic wait_idle();
    while (remaining > 0 || start_valid || m_busy) @(posedge clk);
    repeat (3) @(posedge clk);
  endtask

  task automatic set_mode(bit v);
    wait_idle();
    @(negedge clk);
    mode3 = v;
    sclk_grace = 3;
    repeat (4) @(posedge clk);
  endtask

  task automatic reset_mid_transfer();
    int at = $urandom_range(LEN - 1, 1);
    dmode = 0; remaining = 3;
    while (!(m_busy && m_t >= at)) @(posedge clk);
    #3;
    aborting = 1;
    rst_n = 0;
    #1;
    if (cs_n !== 1'b1)        fail("cs_n not 1 right after async reset");
    if (start_ready !== 1'b1) fail("start_ready not 1 right after async reset");
    if (!mode3 && sclk !== 1'b0) fail("sclk not 0 right after async reset (mode 0)");
    remaining = 0; start_valid = 0;
    m_busy = 0; m_done = 0; last_rx_ok = 0;
    rx_exp_q.delete(); tx_exp_q.delete(); slave_q.delete();
    repeat (3) @(posedge clk);
    #1;
    if (cs_n !== 1'b1 || start_ready !== 1'b1) fail("outputs during reset");
    @(negedge clk);
    rst_n = 1;
    aborting = 0;
    sclk_grace = 2;
    repeat (3) @(posedge clk);
  endtask

  initial begin
    int nsweep = FULL ? 65536 : 300;
    // 1. reset with no clock edge (mode 0)
    #2 rst_n = 0;
    #2;
    if (cs_n !== 1'b1 || start_ready !== 1'b1 || sclk !== 1'b0) fail("outputs after async reset with no clock");
    run_clk = 1;
    repeat (3) @(posedge clk);
    @(negedge clk); rst_n = 1;
    sclk_grace = 2;
    checking = 1;
    repeat (3) @(posedge clk);

    // 2-5: mode 0, every tx x every slave byte, back to back
    dmode = 0;
    sweep = FULL ? 0 : -1; remaining = nsweep;
    wait_idle();
    // mode 3, same
    set_mode(1);
    sweep = FULL ? 0 : -1; remaining = nsweep;
    wait_idle();
    sweep = -1;

    // 6: random gaps, start_valid held during transfers, mode changes between transfers
    for (int i = 0; i < 8; i++) begin
      set_mode(i % 2);
      dmode = 1; remaining = 60;
      wait_idle();
    end

    // 7: reset in the middle of a transfer
    for (int i = 0; i < 12; i++) begin
      set_mode(i % 2);
      reset_mid_transfer();
      dmode = 0; remaining = 2;
      wait_idle();
    end

    if (rx_exp_q.size() != 0) fail("transfers left unfinished");
    $display("day46 T=%0d accepted=%0d completed=%0d errors=%0d", T, n_xfer, n_done, errs);
    if (errs == 0) $display("RESULT PASS"); else $display("RESULT FAIL");
    $finish;
  end
endmodule
