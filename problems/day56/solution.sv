module axil_regs
  (
    input  logic         clk,
    input  logic         rst_n,
    // write address / write data / write response
    input  logic         s_awvalid,
    output logic         s_awready,
    input  logic [11: 0] s_awaddr,
    input  logic         s_wvalid,
    output logic         s_wready,
    input  logic [31: 0] s_wdata,
    input  logic [ 3: 0] s_wstrb,
    output logic         s_bvalid,
    input  logic         s_bready,
    output logic [ 1: 0] s_bresp,
    // read address / read data
    input  logic         s_arvalid,
    output logic         s_arready,
    input  logic [11: 0] s_araddr,
    output logic         s_rvalid,
    input  logic         s_rready,
    output logic [31: 0] s_rdata,
    output logic [ 1: 0] s_rresp,

    // Registers
    output logic [31: 0] ctrl,
    input  logic [31: 0] status_in,
    input  logic [ 7: 0] irq_set,
    output logic         irq
  );

  logic         r_aw_fire;
  logic         r_w_fire;
  logic         r_ar_fire;
  logic         w_aw_fire;
  logic         w_w_fire;
  logic         w_ar_fire;
  logic         w_b_fire;
  logic         w_r_fire;
  logic         w_aw_fire_next;
  logic         w_w_fire_next;

  logic [31: 0] r_ctrl;
  logic [31: 0] r_data;
  logic [ 7: 0] r_irq;

  logic [11: 0] w_wr_addr_next;
  logic [31: 0] w_wr_data_next;
  logic [ 3: 0] w_wr_strb_next;
  logic [11: 0] r_wr_addr;
  logic [31: 0] r_wr_data;
  logic [ 3: 0] r_wr_strb;
  logic [ 1: 0] r_wr_bresp;

  logic [11: 0] w_rd_addr_next;
  logic [11: 0] r_rd_addr;

  typedef enum logic {
    WR_IDLE = 1'b0,
    WR_BVALID = 1'b1
  } wr_state_t;
  wr_state_t r_wr_state;

  typedef enum logic {
    RD_IDLE = 1'b0,
    RD_RVALID = 1'b1
  } rd_state_t;
  rd_state_t r_rd_state;

  assign w_aw_fire      = s_awvalid & s_awready;
  assign w_w_fire       = s_wvalid & s_wready;
  assign w_b_fire       = s_bvalid & s_bready;
  assign w_ar_fire      = s_arvalid & s_arready;
  assign w_r_fire       = s_rvalid & s_rready;

  assign w_aw_fire_next = w_b_fire ? 1'b0: r_aw_fire | w_aw_fire;
  assign w_w_fire_next  = w_b_fire ? 1'b0: r_w_fire | w_w_fire;

  assign s_awready      = r_wr_state == WR_IDLE & ~r_aw_fire;
  assign s_wready       = r_wr_state == WR_IDLE & ~r_w_fire;

  logic w_wr_commit;
  assign w_wr_commit = (r_wr_state == WR_IDLE) &
                       w_aw_fire_next &
                       w_w_fire_next;

  always_ff @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      r_aw_fire  <= 1'b0;
      r_w_fire   <= 1'b0;

      r_wr_state <= WR_IDLE;
    end else begin
      r_aw_fire <= w_aw_fire_next;
      r_w_fire  <= w_w_fire_next;

      case (r_wr_state)
        WR_IDLE: begin
          if (w_wr_commit) begin
            r_wr_state <= WR_BVALID;
            case (w_wr_addr_next[11:2])
              10'h000 : begin
                r_wr_bresp <= 2'b00;
              end
              10'h001 : begin
                r_wr_bresp <= 2'b10;
              end
              10'h002 : begin
                r_wr_bresp <= 2'b00;
              end
              10'h003 : begin
                r_wr_bresp <= 2'b00;
              end
              default: begin
                r_wr_bresp <= 2'b10;
              end
            endcase
          end
        end
        WR_BVALID: begin
          if (s_bvalid & s_bready) begin
            r_wr_state <= WR_IDLE;
          end
        end
        default: begin
          r_wr_state <= WR_IDLE;
        end
      endcase
    end
  end

  generate for (genvar i = 0; i < 8; i++) begin: loop_IRQ
    always_ff @ (posedge clk, negedge rst_n) begin
      if (!rst_n) begin
        r_irq[i] <= 1'b0;
      end else begin
        if (irq_set[i]) begin
          r_irq[i] <= 1'b1;
        end else if (w_wr_commit &
                     w_wr_strb_next[0] &
                     (w_wr_addr_next[11: 2] == 10'h003) &
                     w_wr_data_next[i]) begin
          r_irq[i] <= 1'b0;
        end
      end
    end
  end endgenerate

  generate for (genvar i = 0; i < 4; i++) begin: loop_STATUS
    always_ff @ (posedge clk, negedge rst_n) begin
      if (!rst_n) begin
        r_ctrl[i*8+:8] <= 8'h0;
      end else begin
        if (w_wr_commit &
            (w_wr_addr_next[11: 2] == 10'h000) &
            w_wr_strb_next[i]) begin
                r_ctrl[i*8 +: 8] <= w_wr_data_next[i*8 +: 8];
              end
      end
    end
  end endgenerate

  generate for (genvar i = 0; i < 4; i++) begin: loop_DATA
    always_ff @ (posedge clk, negedge rst_n) begin
      if (!rst_n) begin
        r_data[i*8+:8] <= 8'h0;
      end else begin
        if (w_wr_commit &
            (w_wr_addr_next[11: 2] == 10'h002) &&
            w_wr_strb_next[i]) begin
                r_data[i*8 +: 8] <= w_wr_data_next[i*8 +: 8];
              end
      end
    end
  end endgenerate


  assign w_wr_addr_next = r_aw_fire ? r_wr_addr : s_awaddr;
  assign w_wr_data_next = r_w_fire ? r_wr_data : s_wdata;
  assign w_wr_strb_next = r_w_fire ? r_wr_strb : s_wstrb;

  always_ff @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      r_wr_addr <= 12'h0;
      r_wr_data <= 32'h0;
      r_wr_strb <= 4'h0;
    end else begin
      r_wr_addr <= w_wr_addr_next;
      r_wr_data <= w_wr_data_next;
      r_wr_strb <= w_wr_strb_next;
    end
  end

  assign w_rd_addr_next = r_ar_fire ? r_rd_addr : s_araddr;
  logic w_ar_fire_next;
  assign w_ar_fire_next = w_r_fire ? 1'b0: r_ar_fire | w_ar_fire;

  always_ff @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      r_rd_state <= RD_IDLE;
      r_ar_fire  <= 1'b0;
      r_rd_addr  <= 'h0;
    end else begin
      r_ar_fire <= w_ar_fire_next;
      r_rd_addr <= w_rd_addr_next;

      case (r_rd_state)
        RD_IDLE: begin
          if (w_ar_fire) begin
            r_rd_state <= RD_RVALID;
            case (w_rd_addr_next[11:2])
              10'h000 : begin s_rdata <= r_ctrl         ; s_rresp <= 2'b00; end
              10'h001 : begin s_rdata <= status_in      ; s_rresp <= 2'b00; end
              10'h002 : begin s_rdata <= r_data         ; s_rresp <= 2'b00; end
              10'h003 : begin s_rdata <= {24'h0, r_irq} ; s_rresp <= 2'b00; end
              default : begin s_rdata <= 'h0            ; s_rresp <= 2'b10; end
            endcase
          end
        end
        RD_RVALID: begin
          if (w_r_fire) begin
            r_rd_state <= RD_IDLE;
          end
        end
        default: begin
          r_rd_state <= RD_IDLE;
        end
      endcase
    end
  end


  assign s_bvalid  = r_wr_state == WR_BVALID;
  assign s_bresp   = r_wr_bresp;

  assign ctrl      = r_ctrl;
  assign irq       = |r_irq;

  assign s_rvalid  = r_rd_state == RD_RVALID;
  assign s_arready = r_rd_state == RD_IDLE;

endmodule
