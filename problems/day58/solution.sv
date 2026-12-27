module free_list #(
  parameter int unsigned NUM_PREG = 64,
  parameter int unsigned NUM_AREG = 32,
  localparam int unsigned NUM_FREE = NUM_PREG - NUM_AREG,
  localparam int unsigned PREG_W = $clog2(NUM_PREG),
  localparam int unsigned PTR_W = $clog2(NUM_FREE) + 1
) (
  input  logic              clk,
  input  logic              rst_n,
  // Allocate
  output logic              alloc_valid,
  input  logic              alloc_ready,
  output logic [PREG_W-1:0] alloc_preg,
  // Free at commit
  input  logic              free_valid,
  input  logic [PREG_W-1:0] free_preg,
  // Checkpoint / restore
  output logic [PTR_W-1:0]  head_ptr,
  input  logic              restore_valid,
  input  logic [PTR_W-1:0]  restore_ptr
);

  logic w_alloc_fire;

  logic [PTR_W-1: 0] r_head_ptr;
  logic [PTR_W-1: 0] r_tail_ptr;
  logic [PTR_W-1: 0] w_head_ptr_next;
  logic [PTR_W-1: 0] w_tail_ptr_next;

  logic [PREG_W-1: 0] r_freelist[NUM_FREE];


  assign w_alloc_fire = alloc_valid & alloc_ready;
  assign alloc_valid = (r_head_ptr != r_tail_ptr) & ~restore_valid;
  assign alloc_preg  = r_freelist[r_head_ptr[PTR_W-2:0]];

  always_ff @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      for (int i = 0; i < NUM_FREE; i++) begin
        r_freelist[i] <= NUM_AREG + i;
      end
      r_head_ptr  <= 'h0;
      r_tail_ptr  <= PTR_W'(NUM_FREE);
    end else begin
      r_head_ptr <= w_head_ptr_next;
      r_tail_ptr <= w_tail_ptr_next;

      if (free_valid) begin
        r_freelist[r_tail_ptr[PTR_W-2: 0]] <= free_preg;
      end
    end
  end

  always_comb begin
    w_head_ptr_next = r_head_ptr;
    if (restore_valid) begin
      w_head_ptr_next = restore_ptr;
    end else if (w_alloc_fire) begin
      w_head_ptr_next = r_head_ptr + 'h1;
    end

    w_tail_ptr_next = r_tail_ptr;
    if (free_valid) begin
      w_tail_ptr_next = r_tail_ptr + 'h1;
    end
  end

  assign head_ptr = r_head_ptr;

endmodule
