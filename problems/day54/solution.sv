module sram_fifo #(
  parameter int unsigned WIDTH = 32,
  parameter int unsigned DEPTH = 16
) (
  input  logic              clk,
  input  logic              rst_n,
  input  logic              push_valid,
  output logic              push_ready,
  input  logic [WIDTH-1: 0] push_data,
  output logic              pop_valid,
  input  logic              pop_ready,
  output logic [WIDTH-1: 0] pop_data
);

  logic w_push_fire;
  logic w_pop_fire;
  assign w_push_fire = push_valid & push_ready;
  assign w_pop_fire  = pop_valid & pop_ready;

  logic                        pop_from_sram_valid;
  logic [WIDTH-1: 0]           pop_data_from_sram;

  logic [$clog2(DEPTH+1)-1: 0] r_val_cnt;
  logic [$clog2(DEPTH)-1: 0]   r_wr_sram_addr;
  logic [$clog2(DEPTH)-1: 0]   r_rd_sram_addr;
  always_ff @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      r_val_cnt      <= 'h0;
      r_wr_sram_addr <= 'h0;
      r_rd_sram_addr <= 'h0;
    end else begin
      case ({pop_from_sram_valid, w_push_fire})
        2'b01 : begin
          r_val_cnt      <= r_val_cnt + 'h1;
          r_wr_sram_addr <= r_wr_sram_addr + 'h1;
        end
        2'b10 : begin
          r_val_cnt      <= r_val_cnt - 'h1;
          r_rd_sram_addr <= r_rd_sram_addr + 'h1;
        end
        2'b11 : begin
          r_wr_sram_addr <= r_wr_sram_addr + 'h1;
          r_rd_sram_addr <= r_rd_sram_addr + 'h1;
        end
      endcase
    end
  end

  assign push_ready          = ((r_val_cnt + pop_valid) != DEPTH);
  assign pop_from_sram_valid = (r_val_cnt != 'h0) & (~pop_valid | w_pop_fire);

  sram_1r1w
  #(
    .WIDTH(WIDTH),
    .DEPTH(DEPTH)
  ) u_sram
  (
    .clk   (clk                ),
    .we    (w_push_fire        ),
    .waddr (r_wr_sram_addr     ),
    .wdata (push_data          ),
    .re    (pop_from_sram_valid),
    .raddr (r_rd_sram_addr     ),
    .rdata (pop_data_from_sram )
  );

  always_ff @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      pop_valid <= 1'b0;
    end else begin
      if (w_pop_fire) begin
        pop_valid <= pop_from_sram_valid;
      end else if (pop_from_sram_valid) begin
        pop_valid <= 1'b1;
      end
    end
  end

  assign pop_data = pop_data_from_sram;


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
