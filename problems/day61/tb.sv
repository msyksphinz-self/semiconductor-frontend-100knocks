`timescale 1ns/1ps
// Self-checking TB for Day61, written from the Issue spec.
//  1. A cycle model gives the expected scl_oe / sda_oe / cmd_ready / rsp_* for every cycle (checked at every posedge).
//  2. An independent slave looks only at the SCL / SDA lines (START, STOP, bits), answers and stretches the clock.
// rsp_nack / rsp_rdata are checked only with rsp_valid=1 (rsp_rdata only for a successful read). Inputs change at the negedge.
module tb #(parameter int unsigned QDIV = 4);
  localparam int Q = QDIV;
  logic clk = 0, rst_n = 1;
  logic cmd_valid = 0, cmd_ready, cmd_read = 0, rsp_valid, rsp_nack, scl_oe, sda_oe, scl_in, sda_in;
  logic [6:0] cmd_addr = 0;
  logic [7:0] cmd_wdata = 0, rsp_rdata;
  i2c_master #(.QDIV(QDIV)) dut (.*);
  bit run_clk = 0, checking = 0;
  always #5 if (run_clk) clk = ~clk;

  int errs = 0, ncmd = 0, nrd = 0, nan = 0, ndn = 0, nstr = 0, nstr_stop = 0;
  string phase = "reset";
  task automatic fail(string s);
    errs++;
    if (errs <= 8) $display("FAIL t=%0t [%s] %s", $time, phase, s);
    if (errs >= 30) begin $display("RESULT FAIL (stopped after 30 errors)"); $finish; end
  endtask

  // ---------------- open-drain lines ----------------
  logic s_scl_low = 0, s_sda_low = 0, noise = 0, nbit = 0;
  wire scl = !(scl_oe | s_scl_low), sda = !(sda_oe | s_sda_low);
  assign scl_in = scl;
  assign sda_in = noise ? nbit : sda;          // noise: wrong value outside the sampling cycle

  // ---------------- slave, driven only by the lines ----------------
  logic [7:0] mem [128];
  bit   p_scl = 1, p_sda = 1, ack_a = 1, ack_d = 1, on = 0, rdm = 0, hit = 0;
  int   nb = 0, nstart = 0, nstop = 0, hold = 0, stretch = 0;
  logic [7:0] sh = 0, a = 0;
  string bits = "";
  task automatic s_reset(); on = 0; nb = 0; hold = 0; s_scl_low <= 0; s_sda_low <= 0; p_scl = 1; p_sda = 1; bits = ""; nstart = 0; nstop = 0; endtask
  always @(posedge clk) if (checking && rst_n) begin
    if (hold > 0) begin hold--; if (hold == 0) s_scl_low <= 0; end
    if (p_scl && scl && p_sda && !sda) begin on = 1; nb = 0; nstart++; bits = ""; end
    else if (p_scl && scl && !p_sda && sda) begin on = 0; nstop++; s_sda_low <= 0; end
    else if (on && !p_scl && scl) begin
      sh = {sh[6:0], sda}; nb++;
      if (nb == 9 || nb == 10 || nb == 18) bits = {bits, " "};
      bits = {bits, sda ? "1" : "0"};           // the SCL rise of the STOP symbol is recorded too, as a last 0
    end
    if (on && p_scl && !scl) begin             // SCL fell: the slave may change SDA now
      s_sda_low <= 0;
      if (nb == 8) begin a = sh; rdm = sh[0]; hit = ack_a; s_sda_low <= ack_a; end
      if (hit && rdm && nb >= 9 && nb < 17) s_sda_low <= !mem[a[7:1]][16 - nb];
      if (hit && !rdm && nb == 17) begin s_sda_low <= ack_d; if (ack_d) mem[a[7:1]] = sh; end
      if (stretch > 0 && nb > 0 && $urandom_range(99) < stretch) begin
        s_scl_low <= 1; hold = $urandom_range(6 * Q, 1);
        if (hold > 2 * Q) begin nstr++; if (nb == 18) nstr_stop++; end
      end
    end
    p_scl = scl; p_sda = sda;
  end

  // ---------------- cycle model ----------------
  // sym 0: START, 1-8: address + R/W, 9: ACK, 10-17: data, 18: ACK, 19: STOP, -1: idle
  int   sym = -1, ph = 0, cnt = 0, len = 0, last_len = 0;
  bit   m_rsp = 0, m_nack = 0, m_rd = 0, e_scl, e_sda, acc = 0, d;
  logic [7:0] m_a = 0, m_w = 0, m_r = 0, exp_mem = 0;
  function automatic bit drv(int s);           // value the master puts on SDA in a bit symbol (1: release)
    if (s <= 8) return m_a[8 - s]; if (s >= 10 && s <= 17 && !m_rd) return m_w[17 - s]; return 1;
  endfunction
  task automatic m_reset(); sym = -1; ph = 0; cnt = 0; m_rsp = 0; acc = 0; endtask
  always @(posedge clk) if (checking && rst_n) begin
    acc = 0; e_scl = 0; e_sda = 0;
    if (sym == 0) begin e_scl = ph == 3; e_sda = ph >= 2; end
    else if (sym == 19) begin e_scl = ph == 0; e_sda = ph <= 1; end
    else if (sym > 0) begin e_scl = ph == 0 || ph == 3; e_sda = !drv(sym); end
    if (scl_oe !== e_scl || sda_oe !== e_sda) fail($sformatf("symbol %0d phase %0d cycle %0d: scl_oe=%b sda_oe=%b expected %b %b", sym, ph, cnt, scl_oe, sda_oe, e_scl, e_sda));
    if (cmd_ready !== (sym < 0)) fail($sformatf("cmd_ready=%b expected %b (symbol %0d)", cmd_ready, sym < 0, sym));
    if (rsp_valid !== m_rsp) fail($sformatf("rsp_valid=%b expected %b", rsp_valid, m_rsp));
    else if (m_rsp) begin
      if (rsp_nack !== m_nack) fail($sformatf("rsp_nack=%b expected %b", rsp_nack, m_nack));
      if (m_rd && !m_nack && rsp_rdata !== m_r) fail($sformatf("rsp_rdata=%h expected %h", rsp_rdata, m_r));
      if (m_rd && !m_nack && !(m_r === exp_mem)) fail("TB error: slave and model disagree");
    end
    m_rsp = 0; len++;
    if (sym < 0) begin
      if (cmd_valid) begin sym = 0; ph = 0; cnt = 0; m_a = {cmd_addr, cmd_read}; m_w = cmd_wdata; m_rd = cmd_read; m_nack = 0; acc = 1; len = 0; ncmd++; exp_mem = mem[cmd_addr]; if (cmd_read) nrd++; end
    end else begin
      if (ph == 2 && cnt == 0 && sym > 0 && sym < 19) begin
        d = sda_in;
        if (sym == 9 && d) begin m_nack = 1; nan++; end
        if (sym == 18 && d && !m_rd) begin m_nack = 1; ndn++; end
        if (sym >= 10 && sym <= 17) m_r = {m_r[6:0], d};
      end
      if (!(ph == 1 && sym > 0 && !scl_in)) cnt++;
      if (cnt == Q) begin
        cnt = 0; ph++;
        if (ph == 4) begin
          ph = 0;
          if (sym == 19) begin sym = -1; m_rsp = 1; last_len = len; end
          else if (sym == 9 && m_nack) sym = 19; else sym++;
        end
      end
    end
  end

  // ---------------- stimulus ----------------
  bit noisy = 0;
  task automatic step();
    @(negedge clk);
    noise = noisy && !(sym > 0 && sym < 19 && ph == 2 && cnt == 0); nbit = 1'($urandom);
  endtask
  task automatic cmd(bit rd, int ad, int wd, bit aa = 1, bit ad_ = 1);
    int s0, p0, t; logic [7:0] before_; t = 0; s0 = nstart; p0 = nstop; before_ = mem[ad];
    ack_a = aa; ack_d = ad_; cmd_valid = 1; cmd_read = rd; cmd_addr = 7'(ad); cmd_wdata = 8'(wd);
    do begin step(); t++; end while (!acc && t < 10);
    if (!acc) begin fail("command not accepted"); cmd_valid = 0; return; end
    while (!m_rsp && t < 20 * 4 * Q + 20 * 8 * Q) begin       // everything on cmd_* must be ignored now
      cmd_valid = 1'($urandom); cmd_read = 1'($urandom); cmd_addr = 7'($urandom); cmd_wdata = 8'($urandom);
      step(); t++;
      if (m_rsp) cmd_valid = 0;
    end
    cmd_valid = 0;
    if (!m_rsp) fail("transfer did not finish");
    if (nstart - s0 != 1 || nstop - p0 != 1) fail($sformatf("%0d START and %0d STOP on the bus, expected 1 and 1", nstart - s0, nstop - p0));
    if (!rd && mem[ad] !== ((aa && ad_) ? 8'(wd) : before_)) fail($sformatf("slave memory[%h]=%h after a write of %h", ad, mem[ad], wd));
  endtask
  task automatic idle(int n); cmd_valid = 0; repeat (n) step(); endtask
  task automatic rst();
    #2 rst_n = 0; #1 if ({scl_oe, sda_oe, rsp_valid} !== 3'b000) fail("lines not released or rsp_valid not 0 right after async reset");
    m_reset(); s_reset(); cmd_valid = 0; repeat (2) @(negedge clk); m_reset(); s_reset(); rst_n = 1;
  endtask
  task automatic table_row(string e, int symbols);
    if (bits != e) fail($sformatf("bits on SDA '%s' expected '%s'", bits, e));
    if (last_len != symbols * 4 * Q) fail($sformatf("%0d cycles, expected %0d", last_len, symbols * 4 * Q));
  endtask

  initial begin
    foreach (mem[i]) mem[i] = 8'($urandom);
    #2 rst_n = 0; #2 if ({scl_oe, sda_oe, rsp_valid} !== 3'b000) fail("outputs after async reset with no clock");
    run_clk = 1; repeat (3) @(negedge clk); rst_n = 1; checking = 1; idle(5);
    phase = "Issue table";
    cmd(0, 'h50, 'hA5); table_row("10100000 0 10100101 00", 20); idle(3);
    mem['h50] = 8'h3C; cmd(1, 'h50, 0); table_row("10100001 0 00111100 10", 20); idle(3);
    cmd(0, 'h51, 'hFF, 0); table_row("10100010 1 0", 11); idle(3);
    phase = "write data NACK"; cmd(0, 'h12, 'h34, 1, 0); idle(2);
    phase = "back to back"; for (int i = 0; i < 6; i++) cmd(i[0], 'h20 + i / 2, $urandom);
    phase = "every address and data bit"; for (int i = 0; i < 8; i++) begin cmd(0, 1 << (i % 7), 1 << i); cmd(1, 1 << (i % 7), 0); cmd(0, ~(1 << (i % 7)) & 127, ~(1 << i)); cmd(1, ~(1 << (i % 7)) & 127, 0); end
    phase = "sampling cycle"; noisy = 1; repeat (12) cmd(1'($urandom), $urandom_range(127), $urandom, $urandom_range(5) != 0, $urandom_range(3) != 0); noisy = 0; noise = 0; idle(2);
    phase = "clock stretching"; stretch = 100; repeat (15) cmd(1'($urandom), $urandom_range(127), $urandom, $urandom_range(5) != 0, $urandom_range(3) != 0);
    phase = "random";
    repeat (80) begin stretch = $urandom_range(2) * 15; cmd(1'($urandom), $urandom_range(7) * 9, $urandom, $urandom_range(7) != 0, $urandom_range(5) != 0); if ($urandom_range(1)) idle($urandom_range(2 * Q)); end
    phase = "reset in a transfer"; 
    repeat (30) begin
      stretch = $urandom_range(1) * 20; cmd_valid = 1; cmd_read = 1'($urandom); cmd_addr = 7'($urandom); cmd_wdata = 8'($urandom); ack_a = 1; ack_d = 1; step(); cmd_valid = 0;
      repeat ($urandom_range(80 * Q)) step(); rst(); idle($urandom_range(3)); cmd(1, $urandom_range(127), 0);
    end
    phase = "reset in the response cycle"; stretch = 0;
    repeat (3) begin
      cmd(1'($urandom), $urandom_range(127), $urandom);          // returns in the cycle with rsp_valid=1
      if (rsp_valid !== 1'b1) fail("rsp_valid is not 1 before the reset");
      rst(); idle(2);
    end
    idle(4);
    if (nan == 0 || ndn == 0 || nrd == 0 || nstr == 0 || nstr_stop == 0) fail("TB error: a required case never happened");
    $display("day61 QDIV=%0d commands=%0d reads=%0d addr_nack=%0d data_nack=%0d stretched=%0d stretched_stop=%0d errors=%0d", Q, ncmd, nrd, nan, ndn, nstr, nstr_stop, errs);
    if (errs == 0) $display("RESULT PASS"); else $display("RESULT FAIL");
    $finish;
  end
endmodule
