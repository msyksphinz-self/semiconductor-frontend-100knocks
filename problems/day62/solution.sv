module axi_write_slave #(
  parameter int unsigned ID_W = 4
) (
  input  logic            clk,
  input  logic            rst_n,
  // AW
  input  logic            s_awvalid,
  output logic            s_awready,
  input  logic [ID_W-1:0] s_awid,
  input  logic [11:0]     s_awaddr,
  input  logic [ 7:0]     s_awlen,   // beat 数 - 1
  input  logic [ 2:0]     s_awsize,  // 3'b010: 4 byte
  input  logic [ 1:0]     s_awburst, // 2'b01: INCR
  // W
  input  logic            s_wvalid,
  output logic            s_wready,
  input  logic [31:0]     s_wdata,
  input  logic [ 3:0]     s_wstrb,
  input  logic            s_wlast,
  // B
  output logic            s_bvalid,
  input  logic            s_bready,
  output logic [ID_W-1:0] s_bid,
  output logic [ 1:0]     s_bresp,
  // Memory write port
  output logic            mem_we,
  output logic [ 9:0]     mem_addr, // word address
  output logic [31:0]     mem_wdata,
  output logic [ 3:0]     mem_wstrb
);

  typedef enum logic [ 1: 0] {
    IDLE   = 0,
    GET_AW = 1,
    GET_W  = 2,
    PUT_B  = 3
  } state_t;

  state_t r_state;
  logic [     9: 0] r_base_addr;
  logic [ID_W-1: 0] r_awid;
  logic [     7: 0] r_awlen;
  logic r_illegal;
  logic [     7: 0] r_burst_cnt;
  logic r_wlast_err;

  assign s_awready = r_state == IDLE;
  assign s_wready  = r_state == GET_W;
  assign s_bvalid  = r_state == PUT_B;
  assign s_bid     = r_awid;
  assign s_bresp = r_illegal | r_wlast_err ? 2'b10 : 2'b00;

  always_ff @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      r_state <= IDLE;
      r_base_addr <= 'h0;
      r_awid      <= 'h0;
      r_awlen     <= 'h0;

      r_illegal <= 1'b0;
      r_burst_cnt <= 'h0;
      r_wlast_err <= 1'b0;
    end else begin
      case (r_state)
        IDLE: begin
          r_wlast_err <= 1'b0;
          if (s_awvalid & s_awready) begin
            r_base_addr <= s_awaddr[11: 2] ;
            r_awid      <= s_awid   ;
            r_awlen     <= s_awlen  ;

            if ((s_awsize != 3'b010) || (s_awburst != 2'b01)) begin
              r_illegal <= 1'b1;
            end else begin
              r_illegal <= 1'b0;
            end

            r_state <= GET_W;
            r_burst_cnt <= 'h0;
          end
        end
        GET_W: begin
          if (s_wvalid & s_wready) begin
            r_burst_cnt <= r_burst_cnt + 'h1;
            r_base_addr <= r_base_addr + 'h1;
            if (r_burst_cnt == r_awlen) begin
              r_state <= PUT_B;
            end
            if (s_wlast != (r_burst_cnt == r_awlen)) begin
              r_wlast_err <= 1'b1;
            end
          end
        end
        PUT_B: begin
          if (s_bvalid & s_bready) begin
            r_state <= IDLE;
          end
        end
        default: begin
          r_state <= IDLE;
        end
      endcase
    end
  end

  assign mem_we    = r_state == GET_W & s_wvalid & s_wready & !r_illegal;
  assign mem_addr  = r_base_addr;
  assign mem_wdata = s_wdata;
  assign mem_wstrb = s_wstrb;

endmodule
