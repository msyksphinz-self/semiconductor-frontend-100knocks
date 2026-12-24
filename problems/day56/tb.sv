`timescale 1ns/1ps
// Self-checking TB for Day56, written from the Issue spec and two decisions made with the user (2026-12-24):
//  - bvalid rises exactly in the cycle after the later of the AW / W handshakes (registers change at the same time)
//  - accepting the next AW / W / AR in the cycle where bvalid&&bready / rvalid&&rready is allowed but not required
// All outputs are compared with a cycle model just before every posedge; inputs change at the negedge.
module tb;
  logic clk = 0, rst_n = 1;
  logic s_awvalid = 0, s_awready, s_wvalid = 0, s_wready, s_bvalid, s_bready = 0, s_arvalid = 0, s_arready, s_rvalid, s_rready = 0;
  logic [11:0] s_awaddr = 0, s_araddr = 0;
  logic [31:0] s_wdata = 0, s_rdata, ctrl, status_in = 0;
  logic [3:0]  s_wstrb = 0;
  logic [1:0]  s_bresp, s_rresp;
  logic [7:0]  irq_set = 0;
  logic irq;
  axil_regs dut (.*);
  bit run_clk = 0, checking = 0;
  always #5 if (run_clk) clk = ~clk;

  int errs = 0, nw = 0, nr = 0, nslv = 0, nrace = 0, nboth = 0;
  string phase = "reset";
  task automatic fail(string s);
    errs++;
    if (errs <= 8) $display("FAIL t=%0t [%s] %s", $time, phase, s);
    if (errs >= 30) begin $display("RESULT FAIL (stopped after 30 errors)"); $finish; end
  endtask

  // ---------------- model ----------------
  logic [31:0] m_ctrl = 0, m_data = 0, m_rd = 0, h_d; logic [7:0] m_irq = 0;
  logic [11:0] h_a; logic [3:0] h_s; logic [1:0] m_br = 0, m_rr = 0;
  bit have_a = 0, have_w = 0, m_b = 0, m_r = 0, awf, wf, bf, arf, rf;
  int aw_wait = 0, w_wait = 0, ar_wait = 0;
  task automatic m_reset(); m_ctrl = 0; m_data = 0; m_irq = 0; have_a = 0; have_w = 0; m_b = 0; m_r = 0; aw_wait = 0; w_wait = 0; ar_wait = 0; endtask
  function automatic logic [31:0] merge(logic [31:0] o, logic [31:0] d, logic [3:0] s);
    for (int i = 0; i < 4; i++) if (s[i]) o[8*i +: 8] = d[8*i +: 8]; return o; endfunction

  always @(posedge clk) if (checking && rst_n) begin
    logic [7:0] clr;
    clr = 0;
    if (s_bvalid !== m_b) fail($sformatf("bvalid=%b expected %b", s_bvalid, m_b));
    else if (m_b && s_bresp !== m_br) fail($sformatf("bresp=%b expected %b", s_bresp, m_br));
    if (s_rvalid !== m_r) fail($sformatf("rvalid=%b expected %b", s_rvalid, m_r));
    else if (m_r && {s_rresp, s_rdata} !== {m_rr, m_rd}) fail($sformatf("rresp/rdata=%b/%h expected %b/%h", s_rresp, s_rdata, m_rr, m_rd));
    if (ctrl !== m_ctrl) fail($sformatf("ctrl=%h expected %h", ctrl, m_ctrl));
    if (irq !== |m_irq)  fail($sformatf("irq=%b expected %b", irq, |m_irq));
    awf = s_awvalid && s_awready === 1; wf = s_wvalid && s_wready === 1; arf = s_arvalid && s_arready === 1;
    bf = m_b && s_bready; rf = m_r && s_rready;
    if (awf && (have_a || (m_b && !bf))) fail("AW accepted before the previous write finished");
    if (wf  && (have_w || (m_b && !bf))) fail("W accepted before the previous write finished");
    if (arf && m_r && !rf)               fail("AR accepted before the previous read finished");
    // progress: an allowed request must be accepted (also when only one of AW / W is offered)
    aw_wait = (s_awvalid && !awf && !have_a && !m_b) ? aw_wait + 1 : 0;
    w_wait  = (s_wvalid  && !wf  && !have_w && !m_b) ? w_wait + 1 : 0;
    ar_wait = (s_arvalid && !arf && !m_r) ? ar_wait + 1 : 0;
    if (aw_wait == 16) fail("AW not accepted for 16 cycles"); if (w_wait == 16) fail("W not accepted for 16 cycles");
    if (ar_wait == 16) fail("AR not accepted for 16 cycles");
    // read: register values of this cycle
    if (rf) m_r = 0;
    if (arf) begin
      m_r = 1; nr++; m_rr = 2'b00;
      case (s_araddr[11:2]) 0: m_rd = m_ctrl; 1: m_rd = status_in; 2: m_rd = m_data; 3: m_rd = {24'h0, m_irq};
        default: begin m_rd = 0; m_rr = 2'b10; nslv++; end endcase
    end
    // write
    if (bf) m_b = 0;
    if (awf) begin have_a = 1; h_a = s_awaddr; end
    if (wf)  begin have_w = 1; h_d = s_wdata; h_s = s_wstrb; end
    if (have_a && have_w) begin
      have_a = 0; have_w = 0; m_b = 1; nw++; m_br = 2'b00; if (arf) nboth++;
      case (h_a[11:2]) 0: m_ctrl = merge(m_ctrl, h_d, h_s); 2: m_data = merge(m_data, h_d, h_s); 3: clr = h_s[0] ? h_d[7:0] : 8'h0;
        default: begin m_br = 2'b10; nslv++; end endcase
    end
    if (clr & irq_set & m_irq) nrace++;
    m_irq = (m_irq & ~clr) | irq_set;                       // irq_set wins
  end

  // ---------------- directed accesses (one signal set per cycle) ----------------
  bit noise = 0;
  task automatic step(); @(negedge clk); status_in = $urandom; irq_set = (noise && $urandom_range(3) == 0) ? 8'($urandom & $urandom) : 8'h0; endtask
  task automatic wr(int a, logic [31:0] d, logic [3:0] s, int da = 0, int dw = 0, int db = 0);
    bit ga = 0, gw = 0, gb = 0; int t = 0;
    while (!gb && t < 120) begin
      s_awvalid = !ga && t >= da; s_awaddr = s_awvalid ? 12'(a) : 12'($urandom);
      s_wvalid  = !gw && t >= dw; s_wdata = s_wvalid ? d : $urandom; s_wstrb = s_wvalid ? s : 4'($urandom);
      s_bready  = (ga && gw && db == 0); if (ga && gw && db > 0) db--;
      step(); if (awf) ga = 1; if (wf) gw = 1; if (bf) gb = 1; t++;
    end
    s_awvalid = 0; s_wvalid = 0; s_bready = 0; if (!gb) fail("write did not finish");
  endtask
  task automatic rd(int a, int dr = 0);
    bit ga = 0, gr = 0; int t = 0;
    while (!gr && t < 120) begin
      s_arvalid = !ga; s_araddr = s_arvalid ? 12'(a) : 12'($urandom); s_rready = ga && dr == 0; if (ga && dr > 0) dr--;
      step(); if (arf) ga = 1; if (rf) gr = 1; t++;
    end
    s_arvalid = 0; s_rready = 0; if (!gr) fail("read did not finish");
  endtask
  task automatic rd_all(); for (int i = 0; i < 5; i++) rd(4 * i + $urandom_range(3)); endtask

  // ---------------- random traffic on every channel ----------------
  function automatic logic [11:0] ra();
    case ($urandom_range(9)) 0: return 12'h010 + 12'($urandom_range(15)); 1: return 12'($urandom); 2: return 12'(16 << $urandom_range(7)) | 12'($urandom_range(15));
      default: return 12'($urandom_range(15)); endcase
  endfunction
  int na = 0, nd = 0;
  task automatic traffic(int n, int pv, int pr, bit stop = 0);
    repeat (n) begin
      if (!s_awvalid || awf) begin s_awvalid = stop ? (na < nd) : ($urandom_range(99) < pv && na <= nd + 1); if (s_awvalid) na++; s_awaddr = ra(); end
      if (!s_wvalid || wf)   begin s_wvalid  = stop ? (nd < na) : ($urandom_range(99) < pv && nd <= na + 1); if (s_wvalid) nd++; s_wdata = $urandom; s_wstrb = $urandom_range(2) == 0 ? 4'hF : 4'($urandom); end
      if (!s_arvalid || arf) begin s_arvalid = !stop && $urandom_range(99) < pv; s_araddr = ra(); end
      s_bready = stop || $urandom_range(99) < pr; s_rready = stop || $urandom_range(99) < pr;
      step();
    end
  endtask
  task automatic quiet(); traffic(40, 0, 100, 1); s_awvalid = 0; s_wvalid = 0; s_arvalid = 0; s_bready = 0; s_rready = 0; na = 0; nd = 0; awf = 0; wf = 0; arf = 0; endtask
  task automatic rst(); 
    #2 rst_n = 0; #1 if ({s_bvalid, s_rvalid, irq} !== 3'b000 || ctrl !== 0) fail("bvalid / rvalid / irq / ctrl not 0 right after async reset");
    m_reset(); s_awvalid = 0; s_wvalid = 0; s_arvalid = 0; s_bready = 0; s_rready = 0; irq_set = 0; na = 0; nd = 0; awf = 0; wf = 0; arf = 0;
    repeat (2) @(negedge clk); rst_n = 1;
  endtask

  initial begin
    #2 rst_n = 0; #2 if ({s_bvalid, s_rvalid, irq} !== 3'b000 || ctrl !== 0) fail("outputs after async reset with no clock");
    run_clk = 1; repeat (3) @(negedge clk); rst_n = 1; checking = 1;
    phase = "read after reset"; rd_all();
    phase = "AW and W together"; wr('h0, $urandom, 15); wr('h8, $urandom, 15); rd_all();
    phase = "AW first"; wr('h0, $urandom, 15, 0, 1); wr('h8, $urandom, 15, 0, 7); rd_all();
    phase = "W first";  wr('h0, $urandom, 15, 1, 0); wr('h8, $urandom, 15, 7, 0); rd_all();
    phase = "only AW or only W for a long time"; wr('h0, $urandom, 15, 0, 40); wr('h0, $urandom, 15, 40, 0);
    phase = "wstrb"; for (int s = 0; s < 16; s++) for (int r = 0; r < 4; r++) begin wr(4 * r, $urandom, 4'(s), s % 3, r % 2); rd(4 * r); end
    phase = "SLVERR"; for (int i = 4; i < 1024; i = (i < 20) ? i + 1 : i * 2) begin wr(4 * i, '1, 15); rd(4 * i); rd_all(); end wr('h4, '1, 15); wr('hFFC, '1, 15); rd('hFFC); rd_all();
    phase = "response held"; wr('h0, $urandom, 15, 0, 0, 12); rd('h4, 12); wr('h10, 0, 15, 0, 2, 9); rd('h10, 9);
    phase = "IRQ set and W1C"; noise = 1;
    for (int k = 0; k < 150; k++) begin wr('hC, $urandom, 4'($urandom), $urandom_range(2), $urandom_range(2)); if (k % 3 == 0) rd('hC); end
    for (int k = 0; k < 12; k++) begin
      phase = "random"; traffic(700, 70, 60); traffic(300, 100, 100); traffic(300, 30, 90); traffic(300, 95, 15); quiet(); rd_all();
    end
    for (int k = 0; k < 40; k++) begin phase = "reset while busy"; traffic($urandom_range(12, 1), 80, 40); rst(); rd_all(); wr('h0, $urandom, 15); rd('h0); end
    for (int k = 0; k < 8; k++) begin              // reset with only AW or only W accepted: the half write must be forgotten
      phase = "reset after only AW / only W";
      s_awvalid = !k[0]; s_awaddr = 0; s_wvalid = k[0]; s_wdata = '1; s_wstrb = 15;
      for (int t = 0; t < 20 && !(have_a || have_w); t++) step();
      s_awvalid = 0; s_wvalid = 0; if (!(have_a || have_w)) fail("AW / W alone not accepted");
      rst(); if (k[1]) repeat (3) step(); wr('h8, $urandom, 15, k[2] ? 3 : 0, k[2] ? 0 : 3); rd_all();
    end
    if (nrace == 0 || nboth == 0 || nslv == 0) fail("a required case never happened");
    $display("day56 writes=%0d reads=%0d slverr=%0d set_vs_clear=%0d simultaneous_rw=%0d errors=%0d", nw, nr, nslv, nrace, nboth, errs);
    if (errs == 0) $display("RESULT PASS"); else $display("RESULT FAIL");
    $finish;
  end
endmodule
