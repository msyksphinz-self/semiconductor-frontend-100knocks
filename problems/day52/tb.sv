`timescale 1ns/1ps
// Self-checking TB for Day52, written from the Issue spec.
// An independent bit-serial CRC-32 model (LSB first, reflected poly EDB88320) is updated at every posedge,
// and crc (= ~state) is compared on every cycle.
// "No 256-entry table" is checked by reading the RTL.
module tb;
  logic        clk = 0, rst_n = 1, clear = 0, data_valid = 0;
  logic [7:0]  data = '0;
  logic [31:0] crc;

  crc32_8bit dut (.*);

  bit run_clk = 0, checking = 0;
  always #5 if (run_clk) clk = ~clk;

  int errs = 0;
  longint cycles = 0, bytes_in = 0;
  task automatic fail(string s);
    errs++;
    if (errs <= 10) $display("FAIL t=%0t %s crc=%h", $time, s, crc);
    if (errs >= 20) begin $display("RESULT FAIL (stopped after 20 errors)"); $finish; end
  endtask

  // ---------------- bit-serial reference ----------------
  function automatic logic [31:0] step_byte(logic [31:0] s, logic [7:0] d);
    for (int i = 0; i < 8; i++) begin
      logic fb = s[0] ^ d[i];
      s = (s >> 1) ^ (fb ? 32'hEDB8_8320 : 32'h0);
    end
    return s;
  endfunction
  function automatic logic [31:0] crc_of(logic [7:0] m[$]);
    logic [31:0] s = '1;
    foreach (m[i]) s = step_byte(s, m[i]);
    return ~s;
  endfunction

  logic [31:0] m_state = '1;
  always @(posedge clk) if (checking && rst_n) begin
    cycles++;
    if (crc !== ~m_state) fail($sformatf("crc expected %h", ~m_state));
    if (clear)           m_state = '1;
    else if (data_valid) begin m_state = step_byte(m_state, data); bytes_in++; end
  end

  // ---------------- message driver ----------------
  // send a message; gap_pct: chance (0..100) of a bubble before each byte
  task automatic send(logic [7:0] m[$], int gap_pct);
    foreach (m[i]) begin
      while ($urandom_range(99) < gap_pct) begin
        @(negedge clk); data_valid = 0; data = $urandom; clear = 0;
      end
      @(negedge clk); data_valid = 1; data = m[i]; clear = 0;
    end
    @(negedge clk); data_valid = 0; data = $urandom;
  endtask
  task automatic do_clear(bit with_valid);
    @(negedge clk); clear = 1; data_valid = with_valid; data = $urandom;
    @(negedge clk); clear = 0; data_valid = 0;
  endtask
  // crc after the last byte (sampled in the cycle after it)
  task automatic expect_crc(logic [31:0] e, string what);
    @(posedge clk); #1;
    if (crc !== e) fail($sformatf("%s: crc expected %h", what, e));
  endtask

  function automatic void str2q(string s, ref logic [7:0] q[$]);
    q.delete();
    for (int i = 0; i < s.len(); i++) q.push_back(s[i]);
  endfunction

  initial begin
    logic [7:0] m[$], m2[$];
    // 1. reset with no clock
    #2 rst_n = 0;
    #2;
    if (crc !== 32'h0) fail("crc not 0 after async reset with no clock");
    run_clk = 1;
    repeat (3) @(posedge clk);
    @(negedge clk); rst_n = 1;
    checking = 1;
    repeat (2) @(posedge clk);

    // 2. the Issue's table
    if (crc !== 32'h0) fail("empty message: crc not 0");
    str2q("a", m);         send(m, 0);  if (crc_of(m) != 32'hE8B7_BE43) fail("TB model: 'a'");         expect_crc(32'hE8B7_BE43, "\"a\"");
    do_clear(0);
    str2q("abc", m);       send(m, 0);  expect_crc(32'h3524_41C2, "\"abc\"");
    do_clear(0);
    str2q("123456789", m); send(m, 0);  expect_crc(32'hCBF4_3926, "\"123456789\"");
    // 4. the same message with bubbles
    do_clear(0);
    send(m, 60);           expect_crc(32'hCBF4_3926, "\"123456789\" with bubbles");

    // 3, 5. random lengths and data, clear between messages, random bubbles
    for (int k = 0; k < 400; k++) begin
      int len = $urandom_range(64, 1);
      m.delete();
      repeat (len) m.push_back($urandom);
      do_clear(0);
      send(m, $urandom_range(50));
      expect_crc(crc_of(m), "random message");
    end

    // 6. clear and data_valid in the same cycle: the data is dropped
    for (int k = 0; k < 50; k++) begin
      str2q("abc", m);
      send(m, 20);
      do_clear(1);                       // data_valid=1 together with clear
      str2q("123456789", m);
      send(m, 20);
      expect_crc(32'hCBF4_3926, "after clear with data_valid");
    end

    // 7. one flipped bit always changes the CRC
    for (int k = 0; k < 300; k++) begin
      logic [31:0] c1, c2;
      int len = $urandom_range(40, 1);
      int pos;
      m.delete();
      repeat (len) m.push_back($urandom);
      m2 = m;
      pos = $urandom_range(len * 8 - 1);
      m2[pos / 8][pos % 8] = ~m2[pos / 8][pos % 8];
      do_clear(0); send(m, 10);  @(posedge clk); #1; c1 = crc;
      do_clear(0); send(m2, 10); @(posedge clk); #1; c2 = crc;
      if (c1 == c2) fail($sformatf("one-bit error not detected (len %0d, bit %0d)", len, pos));
    end

    // reset in the middle of a message
    for (int k = 0; k < 10; k++) begin
      int cut = $urandom_range(15, 2);
      do_clear(0);
      for (int i = 0; i < cut; i++) begin
        @(negedge clk); data_valid = 1; data = $urandom; clear = 0;
      end
      #2 rst_n = 0; #1;
      if (crc !== 32'h0) fail("crc not 0 right after async reset");
      m_state = '1;
      data_valid = 0; clear = 0;
      repeat (2) @(posedge clk);
      @(negedge clk); rst_n = 1;
      str2q("abc", m); send(m, 0); expect_crc(32'h3524_41C2, "\"abc\" after reset");
    end

    $display("day52 cycles=%0d bytes=%0d errors=%0d", cycles, bytes_in, errs);
    if (errs == 0) $display("RESULT PASS"); else $display("RESULT FAIL");
    $finish;
  end
endmodule
