`timescale 1ns/1ps
// Self-checking TB for Day59, written from the Issue spec.
// In the low phase of every cycle all four CSRs are read combinationally (no clock edge), then the real access is
// applied and rdata / illegal are checked before the posedge. The state is therefore checked after every access.
module tb;
  parameter logic [31:0] HART_ID = 32'h0;
  logic clk = 0, rst_n = 1, csr_valid = 0, rs1_is_zero = 0, illegal;
  logic [1:0] csr_op = 0, priv = 3;
  logic [11:0] csr_addr = 0;
  logic [31:0] wdata = 0, rdata;
  csr_bank #(.HART_ID(HART_ID)) dut (.*);

  int errs = 0, nacc = 0, nill = 0, nwr = 0, npriv = 0, nro = 0;
  string phase = "reset";
  task automatic fail(string s);
    errs++;
    if (errs <= 8) $display("FAIL t=%0t [%s] %s", $time, phase, s);
    if (errs >= 30) begin $display("RESULT FAIL (stopped after 30 errors)"); $finish; end
  endtask

  // ---------------- model ----------------
  logic [31:0] m [4];                       // mie, mtvec, mscratch, mhartid
  logic [11:0] AD [4] = '{12'h304, 12'h305, 12'h340, 12'hF14};
  logic [31:0] MK [4] = '{32'h0000_0888, 32'hFFFF_FFFD, 32'hFFFF_FFFF, 32'h0};
  function automatic void m_reset(); m[0] = 0; m[1] = 0; m[2] = 0; m[3] = HART_ID; endfunction
  function automatic int idx(logic [11:0] a); foreach (AD[i]) if (AD[i] == a) return i; return -1; endfunction

  task automatic peek();
    csr_valid = 1; csr_op = 2'b10; rs1_is_zero = 1; priv = 2'b11; wdata = $urandom;
    foreach (AD[i]) begin csr_addr = AD[i]; #0.2; if (rdata !== m[i] || illegal !== 0) fail($sformatf("CSR %h holds %h (illegal=%b), expected %h", AD[i], rdata, illegal, m[i])); end
    csr_valid = 0;
  endtask
  // one clock cycle with one access
  task automatic acc(bit v, logic [1:0] op, logic [11:0] a, logic [31:0] d, bit z, logic [1:0] p);
    int i; bit wr, ill; logic [31:0] old, nw, er;
    peek();
    csr_valid = v; csr_op = op; csr_addr = a; wdata = d; rs1_is_zero = z; priv = p; #1;
    i = idx(a); wr = (op == 2'b01) || (op[1] && !z);
    ill = v && (op == 2'b00 || i < 0 || p < a[9:8] || (a[11:10] == 2'b11 && wr));
    old = i >= 0 ? m[i] : 0; er = (v && !ill) ? old : 0;
    if (illegal !== ill) fail($sformatf("op=%b addr=%h rs1_is_zero=%b priv=%b valid=%b: illegal=%b expected %b", op, a, z, p, v, illegal, ill));
    if (rdata !== er) fail($sformatf("op=%b addr=%h rs1_is_zero=%b priv=%b valid=%b: rdata=%h expected %h", op, a, z, p, v, rdata, er));
    nacc++; nill += int'(ill); if (v && i >= 0 && p != 3 && op != 0) npriv++; if (v && i == 3 && wr) nro++;
    clk = 1;
    if (v && !ill && wr) begin
      nwr++; nw = op == 2'b01 ? d : op == 2'b10 ? (old | d) : (old & ~d);
      m[i] = (old & ~MK[i]) | (nw & MK[i]);
    end
    #2 clk = 0; #1;
  endtask
  task automatic rst(); #1 rst_n = 0; m_reset(); #1 peek(); #1 rst_n = 1; #1; endtask
  function automatic logic [1:0] rp(); case ($urandom_range(5)) 0: return 0; 1: return 1; default: return 3; endcase endfunction

  initial begin
    #1 rst(); peek();                       // no clock edge so far: the reset must be asynchronous
    phase = "Issue table";
    acc(1, 1, 'h304, 'h80, 0, 3);
    acc(1, 2, 'h304, 'h8, 0, 3); acc(1, 3, 'h304, 'h80, 0, 3); acc(1, 1, 'h304, '1, 0, 3); if (m[0] !== 32'h888) fail("TB error: table");
    acc(1, 2, 'hF14, $urandom, 1, 3); acc(1, 2, 'hF14, 1, 0, 3); acc(1, 1, 'hF14, 0, 1, 3); peek();
    phase = "masks";
    foreach (AD[i]) begin
      acc(1, 1, AD[i], '1, 0, 3); acc(1, 1, AD[i], 0, 1, 3); acc(1, 2, AD[i], '1, 0, 3); acc(1, 3, AD[i], '1, 0, 3);
      for (int b = 0; b < 32; b++) begin acc(1, 2, AD[i], 32'h1 << b, 0, 3); acc(1, 1, AD[i], ~(32'h1 << b), 0, 3); acc(1, 3, AD[i], 32'h1 << b, 0, 3); acc(1, 1, AD[i], 32'h1 << b, 0, 3); end
    end
    phase = "every CSR, op, rs1_is_zero, priv, valid";
    repeat (8) foreach (AD[i]) for (int k = 0; k < 64; k++) if (k[4:3] != 2'b10) begin acc(1, 1, AD[$urandom_range(2)], $urandom, 0, 3); acc(k[5], k[1:0], AD[i], $urandom, k[2], k[4:3]); end
    phase = "all addresses";
    for (int p = 0; p < 4; p++) if (p != 2) for (int a = 0; a < 4096; a++) acc(1, a[0] ? 2'b10 : 2'($urandom), 12'(a), $urandom, a[0] | $urandom_range(1) == 1, 2'(p));
    phase = "random";
    repeat (20000) begin
      logic [11:0] a; a = AD[$urandom_range(3)];
      if ($urandom_range(5) == 0) a ^= 12'h1 << $urandom_range(11); else if ($urandom_range(15) == 0) a = 12'($urandom);
      acc($urandom_range(7) != 0, 2'($urandom_range(9) == 0 ? 0 : $urandom_range(3, 1)), a, $urandom_range(3) == 0 ? 0 : $urandom, $urandom_range(1) == 1, rp());
      if ($urandom_range(999) == 0) rst();
    end
    peek();
    if (npriv == 0 || nro == 0) fail("TB error: a required case never happened");
    $display("day59 access=%0d illegal=%0d write=%0d low_priv=%0d ro_write=%0d errors=%0d", nacc, nill, nwr, npriv, nro, errs);
    if (errs == 0) $display("RESULT PASS"); else $display("RESULT FAIL");
    $finish;
  end
endmodule
