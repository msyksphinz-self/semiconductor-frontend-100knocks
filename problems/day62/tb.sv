`timescale 1ns/1ps
// Self-checking TB for Day62, written from the Issue spec.
//  1. A cycle model gives the expected handshakes, memory writes and responses (checked at every posedge).
//  2. AW and W are driven from two independent queues, so W may come before, with or after its AW.
// Payloads are random while valid=0. mem_addr/wdata/wstrb are checked only with mem_we=1, bid/bresp only with bvalid=1.
// Inputs change at the negedge and stay stable until they are accepted (AXI rule).
module tb #(parameter int unsigned ID_W = 4);
  logic clk = 0, rst_n = 1;
  logic s_awvalid = 0, s_awready, s_wvalid = 0, s_wready, s_wlast = 0, s_bvalid, s_bready = 0, mem_we;
  logic [ID_W-1:0] s_awid = 0, s_bid;
  logic [11:0] s_awaddr = 0;
  logic [7:0]  s_awlen = 0;
  logic [2:0]  s_awsize = 0;
  logic [1:0]  s_awburst = 0, s_bresp;
  logic [31:0] s_wdata = 0, mem_wdata;
  logic [3:0]  s_wstrb = 0, mem_wstrb;
  logic [9:0]  mem_addr;
  axi_write_slave #(.ID_W(ID_W)) dut (.*);
  bit run_clk = 0, checking = 0;
  always #5 if (run_clk) clk = ~clk;

  int errs = 0;
  string phase = "reset";
  task automatic fail(string s);
    errs++;
    if (errs <= 8) $display("FAIL t=%0t [%s] %s", $time, phase, s);
    if (errs >= 30) begin $display("RESULT FAIL (stopped after 30 errors)"); $finish; end
  endtask

  // ---------------- stimulus queues ----------------
  typedef struct packed { logic [ID_W-1:0] id; logic [11:0] addr; logic [7:0] len; logic [2:0] size; logic [1:0] burst; } aw_t;
  typedef struct packed { logic [31:0] data; logic [3:0] strb; logic last; } w_t;
  aw_t awq [$];
  w_t  wq [$];
  int  p_aw = 100, p_w = 100, p_b = 100, aw_wait = 0;    // valid / ready probability in %, AW start delay
  bit  aw_f = 0, w_f = 0;
  always @(negedge clk) if (checking && rst_n) begin
    if (aw_f) begin void'(awq.pop_front()); s_awvalid = 0; end
    if (w_f)  begin void'(wq.pop_front());  s_wvalid = 0; end
    if (aw_wait > 0) aw_wait--;
    else if (!s_awvalid && awq.size() > 0) s_awvalid = $urandom_range(99) < p_aw;
    if (!s_wvalid && wq.size() > 0) s_wvalid = $urandom_range(99) < p_w;
    if (s_awvalid) {s_awid, s_awaddr, s_awlen, s_awsize, s_awburst} = awq[0];
    else begin s_awid = ID_W'($urandom); s_awaddr = 12'($urandom); s_awlen = 8'($urandom); s_awsize = 3'($urandom); s_awburst = 2'($urandom); end
    if (s_wvalid) {s_wdata, s_wstrb, s_wlast} = wq[0];
    else begin s_wdata = $urandom; s_wstrb = 4'($urandom); s_wlast = 1'($urandom); end
    s_bready = $urandom_range(99) < p_b;
  end

  // ---------------- cycle model ----------------
  typedef enum {IDLE, DATA, RESP} st_t;
  st_t st = IDLE;
  aw_t m;
  int  beat = 0, wn = 0;
  bit  uns = 0, bad = 0, e_we;
  logic [9:0]  wa [$];                         // word addresses written by the last burst
  logic [1:0]  last_resp;
  logic [31:0] mem [1024], ref_mem [1024];
  int nb = 0, nbeat = 0, nuns = 0, nbad = 0, nearly_w = 0, nstall_b = 0, ngap = 0, n256 = 0, naw_pend = 0, nrst = 0;
  always @(posedge clk) if (checking && rst_n) begin
    aw_f = s_awvalid && s_awready; w_f = s_wvalid && s_wready;
    if (st != IDLE && s_awready !== 0) fail($sformatf("awready=%b while a burst is in progress", s_awready));
    if (st == IDLE && s_awvalid && s_awready !== 1) fail($sformatf("awready=%b expected 1 in idle with awvalid=1", s_awready));
    if (s_wready !== (st == DATA)) fail($sformatf("wready=%b expected %b", s_wready, st == DATA));
    if (s_bvalid !== (st == RESP)) fail($sformatf("bvalid=%b expected %b", s_bvalid, st == RESP));
    else if (st == RESP) begin
      if (s_bid !== m.id) fail($sformatf("bid=%h expected %h", s_bid, m.id));
      if (s_bresp !== ((uns || bad) ? 2'b10 : 2'b00)) fail($sformatf("bresp=%b expected %b (unsupported=%b wlast error=%b)", s_bresp, (uns || bad) ? 2'b10 : 2'b00, uns, bad));
    end
    e_we = st == DATA && s_wvalid && !uns;
    if (mem_we !== e_we) fail($sformatf("mem_we=%b expected %b (beat %0d of awlen=%0d)", mem_we, e_we, beat, m.len));
    else if (e_we && (mem_addr !== 10'(m.addr[11:2] + beat) || mem_wdata !== s_wdata || mem_wstrb !== s_wstrb))
      fail($sformatf("beat %0d: memory write addr=%h data=%h strb=%b expected %h %h %b", beat, mem_addr, mem_wdata, mem_wstrb, 10'(m.addr[11:2] + beat), s_wdata, s_wstrb));
    if (mem_we === 1) begin wa.push_back(mem_addr); for (int i = 0; i < 4; i++) if (mem_wstrb[i]) mem[mem_addr][8*i +: 8] = mem_wdata[8*i +: 8]; end
    if (e_we) for (int i = 0; i < 4; i++) if (s_wstrb[i]) ref_mem[m.addr[11:2] + beat][8*i +: 8] = s_wdata[8*i +: 8];
    case (st)
      IDLE: begin
        if (s_wvalid) nearly_w++;
        if (s_awvalid) begin
          m = {s_awid, s_awaddr, s_awlen, s_awsize, s_awburst}; beat = 0; bad = 0; wa.delete();
          uns = s_awburst != 2'b01 || s_awsize != 3'b010; st = DATA;
        end
      end
      DATA: begin
        if (s_awvalid) naw_pend++;
        if (!s_wvalid) ngap++;
        else begin
          nbeat++;
          if (s_wlast != (beat == int'(m.len))) bad = 1;
          if (beat == int'(m.len)) st = RESP;
          beat++;
        end
      end
      default: if (s_bready) begin
        st = IDLE; nb++; last_resp = s_bresp; if (uns) nuns++; if (bad) nbad++; if (m.len == 255) n256++;
      end else nstall_b++;
    endcase
  end

  // ---------------- tasks ----------------
  // lastmode 0: correct, 1: one more wlast in the middle, 2: no wlast at the end, 3: both
  task automatic push(int addr, int len, int burst = 1, int size = 2, int lastmode = 0, int id = -1);
    aw_t a; w_t w; int early;
    a.id = ID_W'(id < 0 ? $urandom : id); a.addr = 12'(addr); a.len = 8'(len); a.size = 3'(size); a.burst = 2'(burst);
    awq.push_back(a);
    early = (lastmode[0] && len > 0) ? $urandom_range(len - 1) : -1;
    for (int i = 0; i <= len; i++) begin
      w.data = $urandom; w.strb = $urandom_range(2) == 0 ? 4'hF : 4'($urandom);
      w.last = (i == len) ? !lastmode[1] : (i == early); wq.push_back(w);
    end
  endtask
  task automatic drain();
    int t = 0;
    while ((awq.size() > 0 || wq.size() > 0 || st != IDLE) && t < 60000) begin @(negedge clk); #1; t++; end
    if (t >= 60000) fail("the bursts did not finish");
  endtask
  task automatic compare(); foreach (mem[i]) if (mem[i] !== ref_mem[i]) begin fail($sformatf("memory[%h]=%h expected %h", i, mem[i], ref_mem[i])); break; end endtask
  task automatic row(int addr, int n, logic [1:0] resp);
    drain();
    if (wa.size() != n) fail($sformatf("%0d memory writes, expected %0d", wa.size(), n));
    else foreach (wa[i]) if (wa[i] !== 10'(addr + i)) fail($sformatf("write %0d went to word %h expected %h", i, wa[i], addr + i));
    if (last_resp !== resp) fail($sformatf("bresp=%b expected %b", last_resp, resp));
  endtask
  task automatic rnd(int maxlen);
    int len, ad, b, s, lm; b = 1; s = 2; lm = 0;
    len = $urandom_range(maxlen); ad = $urandom_range(1023 - len) * 4 + $urandom_range(3);
    case ($urandom_range(9)) 0: b = $urandom_range(1) * 2; 1: s = ($urandom_range(6) + 3) % 8; 2, 3: lm = $urandom_range(3, 1); 4: begin b = 3; lm = $urandom_range(3); end default: ; endcase
    push(ad, len, b, s, lm);
  endtask
  task automatic rst();
    #2 rst_n = 0; #1 if ({s_bvalid, mem_we} !== 2'b00) fail("bvalid or mem_we not 0 right after async reset");
    awq.delete(); wq.delete(); st = IDLE; aw_f = 0; w_f = 0; s_awvalid = 0; nrst++;
    foreach (mem[i]) mem[i] = ref_mem[i];
    repeat (2) begin @(negedge clk); s_wvalid = 1; #1 if ({s_bvalid, mem_we} !== 2'b00) fail("bvalid or mem_we not 0 during reset"); end
    s_wvalid = 0; rst_n = 1;
  endtask

  initial begin
    foreach (mem[i]) begin mem[i] = $urandom; ref_mem[i] = mem[i]; end
    s_wvalid = 1;
    #2 rst_n = 0; #2 if ({s_bvalid, mem_we} !== 2'b00) fail("bvalid or mem_we not 0 after async reset with no clock");
    s_wvalid = 0; run_clk = 1; repeat (3) @(negedge clk); rst_n = 1; checking = 1; repeat (3) @(negedge clk);
    phase = "Issue table";
    push('h100, 3); row('h40, 4, 0);
    push('h20C, 0); row('h83, 1, 0);
    push('h100, 1, 2); row(0, 0, 2);
    push('h100, 2, 1, 2, 3); void'(wq.pop_back()); void'(wq.pop_back()); void'(wq.pop_back());
    wq.push_back({32'h11111111, 4'hF, 1'b0}); wq.push_back({32'h22222222, 4'hF, 1'b1}); wq.push_back({32'h33333333, 4'hF, 1'b0}); row('h40, 3, 2);
    phase = "good burst after an error"; push('h300, 2); row('hC0, 3, 0);
    phase = "wlast only missing at the end"; push('h40, 3, 1, 2, 2); row('h10, 4, 2); push('h44, 0, 1, 2, 2); row('h11, 1, 2);
    phase = "wlast only too early"; push('h40, 5, 1, 2, 1); row('h10, 6, 2);
    phase = "every awburst and awsize"; for (int b = 0; b < 4; b++) for (int s = 0; s < 8; s++) begin push('h80, 1, b, s); row('h20, (b == 1 && s == 2) ? 2 : 0, (b == 1 && s == 2) ? 0 : 2); end
    phase = "awaddr[1:0] ignored"; for (int i = 0; i < 4; i++) begin push('h7F8 + i, 3); row('h1FE, 4, 0); end
    phase = "256 beats"; push(0, 255); row(0, 256, 0); push('hC00, 255); row('h300, 256, 0); push('h400, 255, 2); row(0, 0, 2); push('h400, 255, 1, 2, 2); row('h100, 256, 2);
    phase = "W before AW"; repeat (4) begin aw_wait = 12; rnd(5); drain(); end
    phase = "back to back"; repeat (20) rnd(6); drain(); compare();
    phase = "random";
    repeat (50) begin
      p_aw = $urandom_range(100, 15); p_w = $urandom_range(100, 15); p_b = $urandom_range(100, 10);
      repeat (6) rnd($urandom_range(3) == 0 ? 40 : 7);
      drain(); compare();
    end
    phase = "reset in a burst";
    repeat (30) begin
      p_aw = 100; p_w = $urandom_range(100, 50); p_b = $urandom_range(60, 10);
      repeat (3) rnd(7); repeat ($urandom_range(25)) @(negedge clk);
      rst(); repeat ($urandom_range(2)) @(negedge clk); p_b = 100; rnd(4); drain(); compare();
    end
    phase = "reset in the response"; p_aw = 100; p_w = 100;
    repeat (3) begin p_b = 0; push('h10, 2, 0); while (st != RESP) @(negedge clk); rst(); p_b = 100; push('h20, 2); row('h8, 3, 0); end
    compare();
    if (nuns == 0 || nbad == 0 || nearly_w == 0 || nstall_b == 0 || ngap == 0 || n256 == 0 || naw_pend == 0) fail("TB error: a required case never happened");
    $display("day62 ID_W=%0d bursts=%0d beats=%0d unsupported=%0d wlast_error=%0d w_before_aw=%0d w_gap=%0d b_stall=%0d aw_pending=%0d resets=%0d errors=%0d", ID_W, nb, nbeat, nuns, nbad, nearly_w, ngap, nstall_b, naw_pend, nrst, errs);
    if (errs == 0) $display("RESULT PASS"); else $display("RESULT FAIL");
    $finish;
  end
endmodule
