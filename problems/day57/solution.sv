module dm_cache (
    input  logic        clk,
    input  logic        rst_n,
    // CPU
    input  logic        req_valid,
    output logic        req_ready,
    input  logic [31:0] req_addr,
    output logic        resp_valid,
    input  logic        resp_ready,
    output logic [31:0] resp_data,
    // Memory
    output logic        mem_req_valid,
    input  logic        mem_req_ready,
    output logic [31:0] mem_req_addr,
    input  logic        mem_resp_valid,
    input  logic [31:0] mem_resp_data
);

  typedef enum logic [ 1: 0] {
    IDLE = 0,
    MEM_REQ = 1,
    REFILL = 2,
    RESP = 3
  } state_t;

  typedef struct packed {
    logic                valid;
    logic [21: 0]        tag;
    logic [ 3: 0][31: 0] data;
  } cache_line_t;

  state_t      r_state;
  cache_line_t r_cache_array[64];

  logic [21: 0] w_req_tag;
  logic [ 5: 0] w_req_index;

  logic [31: 0] r_mem_addr;
  logic [21: 0] w_mem_tag;
  logic [ 5: 0] w_mem_index;
  logic [ 1: 0] w_mem_word;

  logic [ 1: 0] r_resp_cnt;

  assign w_req_tag   = req_addr[31:10];
  assign w_req_index = req_addr[ 9: 4];

  assign w_mem_tag   = r_mem_addr[31:10];
  assign w_mem_index = r_mem_addr[ 9: 4];
  assign w_mem_word  = r_mem_addr[ 3: 2];

  always_ff @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      for (int i = 0; i < 64; i++) begin
        r_cache_array[i].valid <= 1'b0;
      end
      r_state <= IDLE;
    end else begin
      case (r_state)
        IDLE: begin
          if (req_valid & req_ready) begin

            r_mem_addr <= req_addr;

            if (r_cache_array[w_req_index].valid &
                (r_cache_array[w_req_index].tag == w_req_tag)) begin
               r_state <= RESP;
            end else begin
               r_state <= MEM_REQ;
            end
          end
        end
        MEM_REQ: begin
          if (mem_req_valid & mem_req_ready) begin
            r_state <= REFILL;
            r_resp_cnt <= 'h0;
          end
        end
        REFILL: begin
          if (mem_resp_valid) begin
            if (r_resp_cnt == 4-1) begin
              r_cache_array[w_mem_index].valid <= 1'b1;
              r_cache_array[w_mem_index].tag   <= w_mem_tag;
              r_state <= RESP;
            end
            r_resp_cnt <= r_resp_cnt + 'h1;
            r_cache_array[w_mem_index].data[r_resp_cnt] <= mem_resp_data;
          end
        end
        RESP: begin
          if (resp_valid & resp_ready) begin
            r_state <= IDLE;
          end
        end
        default: begin
          r_state <= IDLE;
        end
      endcase
    end
  end

  assign req_ready = r_state == IDLE;

  assign mem_req_valid = (r_state == MEM_REQ);
  assign mem_req_addr  = {r_mem_addr[31: 4], 4'b0000};

  assign resp_valid = (r_state == RESP);
  assign resp_data  = r_cache_array[w_mem_index].data[w_mem_word];

endmodule
