module sram_rdw_bypass #(
  parameter int unsigned WIDTH = 32,
  parameter int unsigned DEPTH = 16
)
  (
    input  logic                      clk,
    input  logic                      rst_n,
    input  logic                      we,
    input  logic [$clog2(DEPTH)-1: 0] waddr,
    input  logic [WIDTH-1: 0]         wdata,
    input  logic                      re,
    input  logic [$clog2(DEPTH)-1: 0] raddr,
    output logic [WIDTH-1: 0]         rdata
  );

  logic [WIDTH-1: 0] rdata_from_sram;

  sram_1r1w
  #(.WIDTH(WIDTH),
    .DEPTH(DEPTH)
  ) sram
  (
    .clk   (clk            ),
    .we    (we             ),
    .waddr (waddr          ),
    .wdata (wdata          ),
    .re    (re             ),
    .raddr (raddr          ),
    .rdata (rdata_from_sram)
  );

  logic [WIDTH-1: 0] rdata_d1;
  logic              rdata_d1_valid;

  always_ff @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      rdata_d1_valid <= 1'b0;
      rdata_d1       <= 'h0;
    end else begin
      if (re) begin
        rdata_d1       <= wdata;
        rdata_d1_valid <= we && (raddr == waddr);
      end
    end
  end

  assign rdata = rdata_d1_valid ? rdata_d1 : rdata_from_sram;

endmodule

// SRAM model given in the Issue (unmodified)
module sram_1r1w #(
    parameter int unsigned WIDTH = 32,
    parameter int unsigned DEPTH = 16
) (
    input  logic                     clk,
    input  logic                     we,
    input  logic [$clog2(DEPTH)-1:0] waddr,
    input  logic [WIDTH-1:0]         wdata,
    input  logic                     re,
    input  logic [$clog2(DEPTH)-1:0] raddr,
    output logic [WIDTH-1:0]         rdata
);
    logic [WIDTH-1:0] mem [DEPTH];
    always_ff @(posedge clk) begin
        if (we) mem[waddr] <= wdata;
        if (re) rdata <= mem[raddr];   // read-first: same address returns old data
    end
endmodule
