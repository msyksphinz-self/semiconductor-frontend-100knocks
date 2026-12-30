module i2c_master #(
  parameter int unsigned QDIV = 4
) (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        cmd_valid,
  output logic        cmd_ready,
  input  logic        cmd_read,
  input  logic [6: 0] cmd_addr,
  input  logic [7: 0] cmd_wdata,
  output logic        rsp_valid,
  output logic        rsp_nack,
  output logic [7: 0] rsp_rdata,

  output logic        scl_oe, // 1: pull SCL to zero, 0: release
  output logic        sda_oe, // 1: pull SDA to zero, 0: release
  input  logic        scl_in, // actual value of SCL
  input  logic        sda_in
);

  typedef enum logic [ 2: 0] {
    IDLE     = 0,
    START    = 1,
    ADDRESS  = 2,
    ADDR_ACK = 3,
    DATA     = 4,
    DATA_ACK = 5,
    STOP     = 6
  } state_t;

  state_t       r_state;
  logic         r_rw;
  logic [ 6: 0] r_addr;
  logic [ 7: 0] r_data;
  logic        r_nack;

  logic [$clog2(QDIV)-1: 0] r_qdiv_cnt;
  logic [ 1: 0]             r_phase_cnt;
  logic [ 2: 0]             r_symbol_cnt;

  assign cmd_ready = r_state == IDLE;

  assign rsp_rdata = r_data;
  assign rsp_nack  =r_nack;

  logic w_stall;
  assign w_stall = (r_state != IDLE) & (r_state != START) & (r_phase_cnt == 1) & !scl_in;

  always @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      r_state      <= IDLE;
      r_qdiv_cnt   <= 'h0;
      r_phase_cnt  <= 'h0;
      r_symbol_cnt <= 'h0;
      rsp_valid    <= 1'b0;
    end else if (!w_stall) begin
      if ((r_state == IDLE) & cmd_valid & cmd_ready) begin
        r_qdiv_cnt <= 'h0;
        r_phase_cnt <= 'h0;
      end else begin
        if (r_qdiv_cnt == QDIV-1) begin
          r_qdiv_cnt <= 'h0;
          if (r_phase_cnt == 3) begin
            r_phase_cnt <= 'h0;
          end else begin
            r_phase_cnt <= r_phase_cnt + 'h1;
          end
        end else begin
          r_qdiv_cnt <= r_qdiv_cnt + 'h1;
        end
      end

      case (r_state)
        IDLE : begin
          rsp_valid <= 1'b0;
          if (cmd_valid & cmd_ready) begin
            r_rw    <= !cmd_read;  // Read=0, Write=1
            r_addr  <= cmd_addr;
            r_data  <= cmd_wdata;
            r_state <= START;
          end
        end
        START : begin
          if ((r_phase_cnt == 3) & (r_qdiv_cnt == QDIV-1)) begin
            r_state <= ADDRESS;
            r_symbol_cnt <= 'h0;
          end
        end
        ADDRESS  : begin
          if ((r_phase_cnt == 3) & (r_qdiv_cnt == QDIV-1)) begin
            if (r_symbol_cnt == 7) begin
              r_symbol_cnt <= 'h0;
              r_state <= ADDR_ACK;
            end else begin
              r_symbol_cnt <= r_symbol_cnt + 'h1;
            end
          end
        end
        ADDR_ACK : begin
          if ((r_phase_cnt == 2) & (r_qdiv_cnt == 0)) begin
           r_nack <= sda_in;
          end
          if ((r_phase_cnt == 3) & (r_qdiv_cnt == QDIV-1)) begin
            if (r_nack == 1'b1) begin
              r_state <= STOP;
            end else begin
              r_state <= DATA;
            end
          end
        end
        DATA : begin
          if ((r_phase_cnt == 3) & (r_qdiv_cnt == QDIV-1)) begin
            if (r_symbol_cnt == 7) begin
              r_symbol_cnt <= 'h0;
              r_state <= DATA_ACK;
            end else begin
              r_symbol_cnt <= r_symbol_cnt + 'h1;
            end
          end
          if (!r_rw & (r_phase_cnt == 2) & (r_qdiv_cnt == 0)) begin
            r_data <= {r_data[ 6: 0], sda_in};
          end
        end
        DATA_ACK : begin
          if ((r_phase_cnt == 3) & (r_qdiv_cnt == QDIV-1)) begin
            r_state <= STOP;
          end
          if (r_rw & (r_phase_cnt == 2) & (r_qdiv_cnt == 0)) begin
           r_nack <= sda_in;
          end
        end
        STOP: begin
          if ((r_phase_cnt == 3) & (r_qdiv_cnt == QDIV-1)) begin
            r_state <= IDLE;
            rsp_valid <= 1'b1;
          end
        end
        default: begin
          r_state <= IDLE;
        end
      endcase
    end
  end

  always_comb begin
    case (r_state)
      START: begin
        scl_oe = r_phase_cnt >= 3;
        sda_oe = r_phase_cnt >= 2;
      end
      ADDRESS: begin
        scl_oe = (r_phase_cnt == 0) || (r_phase_cnt == 3);
        sda_oe = r_symbol_cnt == 7 ? r_rw : ~r_addr[6 - r_symbol_cnt];
      end
      ADDR_ACK: begin
        scl_oe = (r_phase_cnt == 0) || (r_phase_cnt == 3);
        sda_oe = 1'b0;
      end
      DATA: begin
        scl_oe = (r_phase_cnt == 0) || (r_phase_cnt == 3);
        sda_oe = r_rw ? ~r_data[7 - r_symbol_cnt] : 1'b0;
      end
      DATA_ACK: begin
        scl_oe = (r_phase_cnt == 0) || (r_phase_cnt == 3);
        sda_oe = 1'b0;
      end
      STOP: begin
        scl_oe = r_phase_cnt < 1;
        sda_oe = r_phase_cnt < 2;
      end
      default: begin
        scl_oe = 1'b0;
        sda_oe = 1'b0;
      end
    endcase
  end

endmodule
