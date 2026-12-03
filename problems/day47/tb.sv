`timescale 1ns/1ps
// Self-checking TB for Day47, written from the Issue spec and its "決定事項 (2026-12-03)".
//  A: rv_downsizer alone  - cycle-accurate model, s_ready / m_valid / m_data compared every cycle
//  B: rv_upsizer alone    - same
//  C: down -> up chain (32 -> 8 -> 32), end-to-end scoreboard
//  D: up -> down chain (8 -> 32 -> 8), end-to-end scoreboard
// m_data is not checked while m_valid=0. s_ready is not checked while rst_n=0;
// m_valid=0 is checked immediately at reset; s_ready=1 is required from the first cycle after release.
module tb;
  logic clk = 0, rst_n = 1;
  bit run_clk = 0, checking = 0;
  always #5 if (run_clk) clk = ~clk;

  int errs = 0;
  task automatic fail(string s);
    errs++;
    if (errs <= 12) $display("FAIL t=%0t %s", $time, s);
    if (errs >= 25) begin $display("RESULT FAIL (stopped after 25 errors)"); $finish; end
  endtask

  // ---------------- instances ----------------
  // A: downsizer
  logic        a_sv = 0, a_sr, a_mv, a_mr = 0;
  logic [31:0] a_sd = '0;
  logic [7:0]  a_md;
  rv_downsizer dut_a (.clk, .rst_n, .s_valid(a_sv), .s_ready(a_sr), .s_data(a_sd),
                      .m_valid(a_mv), .m_ready(a_mr), .m_data(a_md));
  // B: upsizer
  logic        b_sv = 0, b_sr, b_mv, b_mr = 0;
  logic [7:0]  b_sd = '0;
  logic [31:0] b_md;
  rv_upsizer dut_b (.clk, .rst_n, .s_valid(b_sv), .s_ready(b_sr), .s_data(b_sd),
                    .m_valid(b_mv), .m_ready(b_mr), .m_data(b_md));
  // C: down -> up
  logic        c_sv = 0, c_sr, c_mid_v, c_mid_r, c_mv, c_mr = 0;
  logic [31:0] c_sd = '0, c_md;
  logic [7:0]  c_mid_d;
  rv_downsizer dut_c1 (.clk, .rst_n, .s_valid(c_sv), .s_ready(c_sr), .s_data(c_sd),
                       .m_valid(c_mid_v), .m_ready(c_mid_r), .m_data(c_mid_d));
  rv_upsizer   dut_c2 (.clk, .rst_n, .s_valid(c_mid_v), .s_ready(c_mid_r), .s_data(c_mid_d),
                       .m_valid(c_mv), .m_ready(c_mr), .m_data(c_md));
  // D: up -> down
  logic        d_sv = 0, d_sr, d_mid_v, d_mid_r, d_mv, d_mr = 0;
  logic [7:0]  d_sd = '0, d_md;
  logic [31:0] d_mid_d;
  rv_upsizer   dut_d1 (.clk, .rst_n, .s_valid(d_sv), .s_ready(d_sr), .s_data(d_sd),
                       .m_valid(d_mid_v), .m_ready(d_mid_r), .m_data(d_mid_d));
  rv_downsizer dut_d2 (.clk, .rst_n, .s_valid(d_mid_v), .s_ready(d_mid_r), .s_data(d_mid_d),
                       .m_valid(d_mv), .m_ready(d_mr), .m_data(d_md));

  // ---------------- models of A and B ----------------
  int         ma_cnt = 0, ma_idx = 0;      // bytes left, next byte index
  logic [31:0] ma_w;
  int         mb_cnt = 0;                  // bytes collected for the next word
  bit         mb_full = 0;
  logic [31:0] mb_acc, mb_w;
  // end-to-end scoreboards
  logic [7:0]  qa[$];       // bytes expected out of A
  logic [31:0] qb[$];       // words expected out of B
  logic [7:0]  qb_part[$];  // bytes of B's word being assembled
  logic [31:0] qc[$];
  logic [7:0]  qd[$];
  int na_out = 0, nb_out = 0, nc_out = 0, nd_out = 0;
  bit a_fire, b_fire, c_fire, d_fire;

  always @(posedge clk) if (checking && rst_n) begin
    // ---- A: downsizer ----
    begin
      bit e_mv = (ma_cnt > 0);
      bit e_sr = (ma_cnt == 0) || (ma_cnt == 1 && a_mr);
      if (a_mv !== e_mv) fail($sformatf("A down m_valid=%b expected %b", a_mv, e_mv));
      if (a_sr !== e_sr) fail($sformatf("A down s_ready=%b expected %b (bytes left %0d, m_ready=%b)", a_sr, e_sr, ma_cnt, a_mr));
      if (e_mv && a_md !== ma_w[8*ma_idx +: 8]) fail($sformatf("A down m_data=%h expected %h", a_md, ma_w[8*ma_idx +: 8]));
      if (a_mv && a_mr) begin
        na_out++;
        if (qa.size() == 0) fail("A down: byte out with nothing sent");
        else begin logic [7:0] x = qa.pop_front(); if (a_md !== x) fail($sformatf("A down scoreboard %h expected %h", a_md, x)); end
      end
      if (e_mv && a_mr) begin ma_cnt--; ma_idx++; end
      a_fire = a_sv && e_sr;
      if (a_fire) begin
        ma_w = a_sd; ma_cnt = 4; ma_idx = 0;
        for (int i = 0; i < 4; i++) qa.push_back(a_sd[8*i +: 8]);
      end
    end
    // ---- B: upsizer ----
    begin
      bit e_mv = mb_full;
      bit e_sr = !mb_full || b_mr;
      if (b_mv !== e_mv) fail($sformatf("B up m_valid=%b expected %b", b_mv, e_mv));
      if (b_sr !== e_sr) fail($sformatf("B up s_ready=%b expected %b (full=%b, m_ready=%b)", b_sr, e_sr, mb_full, b_mr));
      if (e_mv && b_md !== mb_w) fail($sformatf("B up m_data=%h expected %h", b_md, mb_w));
      if (b_mv && b_mr) begin
        nb_out++;
        if (qb.size() == 0) fail("B up: word out with nothing sent");
        else begin logic [31:0] x = qb.pop_front(); if (b_md !== x) fail($sformatf("B up scoreboard %h expected %h", b_md, x)); end
      end
      if (e_mv && b_mr) mb_full = 0;
      b_fire = b_sv && e_sr;
      if (b_fire) begin
        mb_acc[8*mb_cnt +: 8] = b_sd;
        qb_part.push_back(b_sd);
        mb_cnt++;
        if (mb_cnt == 4) begin
          mb_w = mb_acc; mb_full = 1; mb_cnt = 0;
          qb.push_back({qb_part[3], qb_part[2], qb_part[1], qb_part[0]});
          qb_part.delete();
        end
      end
    end
    // ---- C: down -> up, end to end ----
    if (c_mv && c_mr) begin
      nc_out++;
      if (qc.size() == 0) fail("C down->up: word out with nothing sent");
      else begin logic [31:0] x = qc.pop_front(); if (c_md !== x) fail($sformatf("C down->up %h expected %h", c_md, x)); end
    end
    c_fire = c_sv && c_sr;
    if (c_fire) qc.push_back(c_sd);
    // ---- D: up -> down, end to end ----
    if (d_mv && d_mr) begin
      nd_out++;
      if (qd.size() == 0) fail("D up->down: byte out with nothing sent");
      else begin logic [7:0] x = qd.pop_front(); if (d_md !== x) fail($sformatf("D up->down %h expected %h", d_md, x)); end
    end
    d_fire = d_sv && d_sr;
    if (d_fire) qd.push_back(d_sd);
  end

  // ---------------- drivers (negedge) ----------------
  // smode: 0 off, 1 always valid, 2 random valid ; rmode: 0 always ready, 1 random, 2 never ready
  int smode = 0, rmode = 0;
  bit table_mode = 0;
  always @(negedge clk) if (run_clk && rst_n && !table_mode) begin
    if (!a_sv || a_fire) begin a_sv = (smode == 1) || (smode == 2 && $urandom_range(2) != 0); a_sd = $urandom; end
    if (!b_sv || b_fire) begin b_sv = (smode == 1) || (smode == 2 && $urandom_range(2) != 0); b_sd = 8'($urandom); end
    if (!c_sv || c_fire) begin c_sv = (smode == 1) || (smode == 2 && $urandom_range(2) != 0); c_sd = $urandom; end
    if (!d_sv || d_fire) begin d_sv = (smode == 1) || (smode == 2 && $urandom_range(2) != 0); d_sd = 8'($urandom); end
    a_mr = rready(); b_mr = rready(); c_mr = rready(); d_mr = rready();
  end
  function automatic logic rready();
    case (rmode)
      0: return 1'b1;
      1: return 1'($urandom_range(1));
      default: return 1'b0;
    endcase
  endfunction

  // ---------------- throughput with no stall ----------------
  task automatic throughput(int n);
    int a0 = na_out, b0 = nb_out, c0 = nc_out, d0 = nd_out;
    smode = 1; rmode = 0;
    repeat (12) @(posedge clk);             // reach steady state
    a0 = na_out; b0 = nb_out; c0 = nc_out; d0 = nd_out;
    repeat (n) @(posedge clk);
    if (na_out - a0 != n)     fail($sformatf("A down: %0d bytes in %0d cycles (expected 1 byte/cycle)", na_out - a0, n));
    if (nb_out - b0 != n / 4) fail($sformatf("B up: %0d words in %0d cycles (expected 1 word / 4 cycles)", nb_out - b0, n));
    if (nc_out - c0 != n / 4) fail($sformatf("C down->up: %0d words in %0d cycles", nc_out - c0, n));
    if (nd_out - d0 != n)     fail($sformatf("D up->down: %0d bytes in %0d cycles", nd_out - d0, n));
  endtask

  task automatic drain();
    smode = 0; rmode = 0;
    @(negedge clk); a_sv = 0; b_sv = 0; c_sv = 0; d_sv = 0;
    repeat (30) @(posedge clk);
    // D (up -> down) may keep up to 3 bytes of a partial word inside the upsizer
    if (qa.size() || qb.size() || qc.size() || qd.size() >= 4) fail("data left after draining");
  endtask

  task automatic mid_reset();
    smode = 2; rmode = 1;
    repeat ($urandom_range(40, 3)) @(posedge clk);
    #3;
    rst_n = 0;
    #1;
    if (a_mv !== 1'b0 || b_mv !== 1'b0 || c_mv !== 1'b0 || d_mv !== 1'b0 || c_mid_v !== 1'b0 || d_mid_v !== 1'b0)
      fail("m_valid not 0 right after async reset");
    // models and scoreboards: everything inside is dropped
    ma_cnt = 0; ma_idx = 0; mb_cnt = 0; mb_full = 0;
    qa.delete(); qb.delete(); qb_part.delete(); qc.delete(); qd.delete();
    a_sv = 0; b_sv = 0; c_sv = 0; d_sv = 0;
    smode = 0;
    repeat (2) @(posedge clk);
    #1;
    if (a_mv || b_mv || c_mv || d_mv) fail("m_valid not 0 during reset");
    @(negedge clk);
    rst_n = 1;
    #1;
    if (a_sr !== 1'b1 || b_sr !== 1'b1 || c_sr !== 1'b1 || d_sr !== 1'b1) fail("s_ready not 1 after reset release");
  endtask

  initial begin
    // 1. reset with no clock
    #2 rst_n = 0;
    #2;
    if (a_mv !== 1'b0 || b_mv !== 1'b0 || c_mv !== 1'b0 || d_mv !== 1'b0) fail("m_valid not 0 after async reset");
    run_clk = 1;
    repeat (3) @(posedge clk);
    @(negedge clk); rst_n = 1;
    #1;
    if (a_sr !== 1'b1 || b_sr !== 1'b1) fail("s_ready not 1 after reset");
    checking = 1;

    // 2. the two tables in the Issue (A and B, stall-free)
    table_mode = 1;
    a_mr = 1; b_mr = 1;
    a_sv = 1; a_sd = 32'h4433_2211;            // cycle 0
    b_sv = 1; b_sd = 8'h11;
    if (a_mv !== 1'b0 || !a_sr) fail("table: down cycle 0 (m_valid=0, s_ready=1)");
    @(negedge clk); a_sd = 32'h8877_6655; b_sd = 8'h22;   // cycle 1
    @(negedge clk); b_sd = 8'h33;                          // cycle 2
    @(negedge clk); b_sd = 8'h44;                          // cycle 3
    @(negedge clk); b_sv = 0;                              // cycle 4
    if (!(a_mv && a_md == 8'h44 && a_sr)) fail("table: down cycle 4 (m_data=44, s_ready=1)");
    if (!(b_mv && b_md == 32'h4433_2211)) fail("table: up cycle 4 (m_data=44332211)");
    @(negedge clk); a_sv = 0;                              // cycle 5
    if (!(a_mv && a_md == 8'h55 && !a_sr)) fail("table: down cycle 5 (m_data=55, s_ready=0)");
    table_mode = 0;
    drain();

    // 6. stall-free throughput
    throughput(400);
    drain();
    // 3-5. random valid / ready
    smode = 2; rmode = 1;
    repeat (20000) @(posedge clk);
    // long stall with valid data waiting
    smode = 1; rmode = 2;
    repeat (200) @(posedge clk);
    rmode = 1;
    repeat (2000) @(posedge clk);
    drain();
    // full speed source, random sink and the reverse
    smode = 1; rmode = 1; repeat (5000) @(posedge clk);
    smode = 2; rmode = 0; repeat (5000) @(posedge clk);
    drain();
    // 7. reset in the middle
    for (int i = 0; i < 20; i++) begin
      mid_reset();
      smode = 2; rmode = 1;
      repeat (300) @(posedge clk);
      drain();
    end
    throughput(200);
    drain();

    $display("day47 bytes_down=%0d words_up=%0d words_down_up=%0d bytes_up_down=%0d errors=%0d",
             na_out, nb_out, nc_out, nd_out, errs);
    if (na_out < 1000 || nb_out < 1000 || nc_out < 1000 || nd_out < 1000) fail("too little traffic");
    if (errs == 0) $display("RESULT PASS"); else $display("RESULT FAIL");
    $finish;
  end
endmodule
