# 半導体フロントエンド設計100本ノック (53) PWM + Prescaler (shadow register)

半導体フロントエンド設計100本ノック、第53問。

今回はprescaler付きのPWMを設計した。PWMは、周期の中でHighになる時間の割合（duty比）を変えて、出力の平均値を制御する信号である。

カウンタを2つ並べれば波形は出せる。難しいのは、動作中に設定を変えたときに崩れた波形を出さないことと、出力をFFから出しながらタイミングを仕様に合わせることだった。

課題の詳細は[Day53 Issue](https://github.com/msyksphinz-self/semiconductor-frontend-100knocks/issues/53)。

## 今回の問題

### 仕様

- `cfg_valid=1`のposedgeで`cfg_prescale`、`cfg_period`、`cfg_duty`をshadow registerへ取り込む。
- 1 tickは`prescale + 1` cycle、1周期は`period + 1` tick。
- 周期の先頭から`min(duty, period + 1)` tickの間`pwm=1`、残りは0。
- `enable=0`の間は`pwm=0`、内部カウンタは0。shadowの値は毎cycle動作中の設定へコピーされる。
- `enable`が0から1に変わったposedgeの次のcycleを周期の先頭とする。
- `enable=1`の間は、周期の境界でだけshadowの値を反映する。周期の最後のcycleと同時の`cfg_valid`も、次の周期から使う。
- `period_tick`は、周期の最後のcycleに1 cycleだけ1になる。
- `pwm`と`period_tick`はFFから直接出力する。
- resetはactive-lowの非同期reset。

```systemverilog
module pwm_prescaler (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       enable,
    input  logic       cfg_valid,
    input  logic [7:0] cfg_prescale,
    input  logic [7:0] cfg_period,
    input  logic [7:0] cfg_duty,
    output logic       pwm,
    output logic       period_tick
);
```

`prescale=1, period=3, duty=2`なら、1 tickが2 cycle、1周期が8 cycleで、先頭の4 cycleがHighになる。

| 周期先頭からのcycle | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| `pwm` | 1 | 1 | 1 | 1 | 0 | 0 | 0 | 0 |
| `period_tick` | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 1 |

### `enable`と`cfg_valid`の役割

最初は、`enable`がshadow registerに取り込むための信号なのかと迷った。実際は別の役割である。

| 信号 | 役割 |
|---|---|
| `cfg_valid` | `cfg_*`をshadowに取り込む。`enable`の値によらず働く |
| `enable` | カウンタと出力を動かす（1）か、止める（0）か |

## shadow registerがないと何が起きるか

`prescale=1, period=3, duty=3`（High 6 cycle、周期8 cycle）で動いている途中に、`period=5, duty=1`（High 2 cycle、周期12 cycle）を書き込んだ。上の青い波形が今回のRTL、下の赤い波形は、比較のために境界まで待つ処理を外したコピーである。

![設定変更の波形](figures/day53-pwm-wave.png)

- **今回のRTL**：cycle 10で書き込んだ設定はshadowに入るだけで、その周期は元の設定のまま最後まで続く。次の周期の先頭（cycle 16）から新しい設定になる。
- **待たない場合**：書き込んだ直後にHighが途中で切れ、3 cycleのパルスが出る。古い設定の6 cycleでも、新しい設定の2 cycleでもない。

## RTL

`r_tick_cnt`が1 tickの中のcycleを、`r_period_cnt`が周期の中のtickを数える。

```systemverilog
r_cfg_prescale <= w_cfg_prescale;
r_cfg_period   <= w_cfg_period;
r_cfg_duty     <= w_cfg_duty;

if (enable) begin
  if (r_tick_cnt == w_cfg_prescale) begin
    r_tick_cnt <= 'h0;
    if (r_period_cnt == w_cfg_period) begin
      r_period_cnt <= 'h0;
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
  r_tick_cnt   <= 'h0;
  r_period_cnt <= 'h0;
  pwm          <= 1'b0;
  period_tick  <= 1'b0;
end
```

（実際のRTLには、周期の終わりと`enable=0`のときに`r_cfg_*`へshadowを入れる代入も残っている。次のcycleは必ずカウンタが両方0になり、`r_cfg_*`は使われないので、結果には影響しない。）

### カウンタは出力より1 cycle先を数えている

`enable=1`を取り込んだposedgeで、カウンタはもう1つ進む。一方、`pwm`はそのposedgeでFFに入り、次のcycleに出てくる。つまり、カウンタの値は「次のcycleに出す位置」を表している。だから、カウンタと設定をそのまま比べてFFに入れれば、タイミングはちょうど合う。

### 使う設定を選ぶ

周期の先頭、つまりカウンタが両方0のときだけ、最新の設定を選ぶ。

```systemverilog
assign w_cfg_duty = (r_period_cnt == 'h0 & r_tick_cnt == 'h0)
                    ? (cfg_valid ? cfg_duty : r_shadow_duty)
                    : r_cfg_duty;
```

`cfg_valid`と同じposedgeでは、shadowはまだ古い値である。そのため、`cfg_valid=1`なら入力の`cfg_*`を直接使う。停止中はカウンタが0なので、「停止中は毎cycle反映」と「`enable`の0→1と同時の`cfg_valid`」も、この1つの式で満たせる。

先頭で選んだ設定は`r_cfg_*`に保存し、周期が終わるまで使い続ける。

## 間違えたところ

**最初の版**：`enable`を使っていなかった。`pwm`の極性が逆で、resetもなかった。`period_tick`は組合せ出力で、reset中にカウンタと設定がどちらも0になり、`0 == 0`で1が出ていた。

**`-1`で補正しようとした**：タイミングを合わせようとして、`r_cfg_duty - 1`や`r_cfg_prescale - 1`と比べていた。dutyはtick単位なので、1 cycleではなく1 tick短くなる。さらに`duty=0`では引き算の結果が大きな数になり、`pwm`が1のままになる。上で書いたとおり、補正は要らなかった。

**設定を読むのが早すぎた**：カウンタが最後の値になったところでshadowを読んでいたので、その後の、周期の最後のcycleに来た`cfg_valid`を取りこぼしていた。

**選んだ設定を保存していなかった**：先頭で最新の設定を選んでも、`r_cfg_*`に保存していなかったので、2 cycle目から古い設定に戻っていた。

## 考察

**`pwm`をFFから出す理由**：比較器の出力は、カウンタの複数bitが同時に変わるときに一瞬乱れることがある。`pwm`はチップの外でスイッチなどを直接動かす信号なので、その乱れがそのまま余計なスイッチングになる。

**`period + 1`のbit幅**：`period=255`なら`period + 1 = 256`で、9 bit必要になる。今回は`r_period_cnt < duty`と比べるだけにして、`period + 1`の計算そのものを避けた。なお、`period=255`では`duty`の最大値255でも255/256までで、常に1にはできない。

**周波数と分解能**：PWMの周波数は`clk / ((prescale + 1) × (period + 1))`で、dutyは`period + 1`段階で調整できる。`period`を大きくすると細かく調整できるが、周波数は下がる。100 MHzで`prescale=0, period=255`なら約391 kHz、`period=15`なら6.25 MHzだが、調整は16段階になる。

**中央揃え**：カウンタを0から上限まで数え、そこから0へ数え戻すようにすると、Highの区間が周期の中央に来る。上下の向きを覚えるFFが必要になり、同じ上限なら周期は約2倍になる。複数の相のスイッチングのタイミングをずらせるので、モーター制御でよく使われる。

## 最終RTLについて

RTLは[problems/day53/solution.sv](../problems/day53/solution.sv)、testbenchは[problems/day53/tb.sv](../problems/day53/tb.sv)に置いてある。

## まとめ

動作中に変えられる設定は、いったんshadow registerに受けて、周期の境界でまとめて反映する。境界と同時に届いた設定を取りこぼさないためには、shadowだけでなく入力も見る必要がある。

**Verilatorのlint（`--lint-only -Wall`）はエラーなしで通した。Issueの仕様と決定事項をもとに別に作成したself-checking testbenchを8 seedで実行し、すべて通った。** testbenchは、cycle単位の参照モデルと`pwm`、`period_tick`を、reset中も含めて毎cycle比べる。Issueの表、各設定の境界値（0と255を含む）、周期の途中・最後のcycle・`enable`の0→1と同時の設定変更、動作途中の`enable=0`とreset、ランダムな設定を確認した。`pwm`と`period_tick`がFFから直接出ていることは、RTLを読んで確認した。
