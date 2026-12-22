module pwm_prescaler
  (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        enable,
    input  logic        cfg_valid,
    input  logic [7: 0] cfg_prescale,
    input  logic [7: 0] cfg_period,
    input  logic [7: 0] cfg_duty,
    output logic        pwm,
    output logic        period_tick
  );

  logic [ 7: 0] r_tick_cnt;
  logic [ 7: 0] r_period_cnt;

  logic [ 7: 0] r_cfg_prescale;
  logic [ 7: 0] r_cfg_period;
  logic [ 7: 0] r_cfg_duty;

  logic [ 7: 0] w_cfg_prescale;
  logic [ 7: 0] w_cfg_period;
  logic [ 7: 0] w_cfg_duty;

  logic [ 7: 0] r_shadow_prescale;
  logic [7 : 0] r_shadow_period;
  logic [ 7: 0] r_shadow_duty;

  always_ff @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      r_cfg_prescale <= 'h0;
      r_cfg_period   <= 'h0;
      r_cfg_duty     <= 'h0;

      pwm            <= 1'b0;
      period_tick    <= 1'b0;

      r_tick_cnt     <= 'h0;
      r_period_cnt   <= 'h0;
    end else begin
      r_cfg_prescale <= w_cfg_prescale;
      r_cfg_period   <= w_cfg_period;
      r_cfg_duty     <= w_cfg_duty;

      if (enable) begin
        if (r_tick_cnt == w_cfg_prescale) begin
          r_tick_cnt <= 'h0;
          if (r_period_cnt == w_cfg_period) begin
            r_period_cnt   <= 'h0;

            r_cfg_prescale <= r_shadow_prescale;
            r_cfg_period   <= r_shadow_period;
            r_cfg_duty     <= r_shadow_duty;
          end else begin
            r_period_cnt <= r_period_cnt + 'h1;
          end
        end else begin
          r_tick_cnt <= r_tick_cnt + 'h1;
        end

        period_tick <= (r_tick_cnt == w_cfg_prescale) &
                       (r_period_cnt == w_cfg_period);
        pwm <= (r_period_cnt < w_cfg_duty);
      end else begin
        r_tick_cnt     <= 'h0;
        r_period_cnt   <= 'h0;

        pwm            <= 1'b0;
        period_tick    <= 1'b0;

        r_cfg_prescale <= r_shadow_prescale;
        r_cfg_period   <= r_shadow_period;
        r_cfg_duty     <= r_shadow_duty;
      end
    end
  end

  assign w_cfg_prescale = (r_period_cnt == 'h0 & r_tick_cnt == 'h0) ? (cfg_valid ? cfg_prescale : r_shadow_prescale) : r_cfg_prescale;
  assign w_cfg_period   = (r_period_cnt == 'h0 & r_tick_cnt == 'h0) ? (cfg_valid ? cfg_period   : r_shadow_period  ) : r_cfg_period  ;
  assign w_cfg_duty     = (r_period_cnt == 'h0 & r_tick_cnt == 'h0) ? (cfg_valid ? cfg_duty     : r_shadow_duty    ) : r_cfg_duty    ;

  always_ff @ (posedge clk, negedge rst_n) begin
    if (!rst_n) begin
      r_shadow_prescale <= 'h0;
      r_shadow_period   <= 'h0;
      r_shadow_duty     <= 'h0;
    end else begin
      if (cfg_valid) begin
        r_shadow_prescale <= cfg_prescale;
        r_shadow_period   <= cfg_period;
        r_shadow_duty     <= cfg_duty;
      end
    end
  end


endmodule
