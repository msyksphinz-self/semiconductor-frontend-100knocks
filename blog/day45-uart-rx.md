# 半導体フロントエンド設計100本ノック (45) UART Receiver (8N1, 16x Oversampling)

半導体フロントエンド設計100本ノック、第45問。

今回はUARTの受信器を設計してみた。Day44の送信器と対になる回路で、clock線のない1本の信号線から、start bitを手がかりに1 byteを取り出す。

受信の流れそのものより、出力側でつまずいた。framing errorとoverrunのときに、どのデータを残し、どのフラグを何cycle立てるか。ここで何度も行ったり来たりした。

課題の詳細は[Day45 Issue](https://github.com/msyksphinz-self/semiconductor-frontend-100knocks/issues/45)。

## 今回の問題：bitの中央でサンプルする受信器

UARTにはclock線がないので、受信側は自分のclockで線を観測し、start bitの立ち下がりを基準に**各bitの中央**でサンプルする。

### 仕様

- フレーム形式は8N1、LSB first。線のidleは1。
- `CLKS_PER_TICK >= 1`（デフォルト54）。16 tickが1 bitである。
- `rxd`は非同期入力として2FF synchronizerを通す。synchronizerのreset値は1。以下の判定はすべて同期後の値で行う。
- idle中に同期後の`rxd=0`を検出したcycleをtick 0とし、次のtickでサンプルする。

| サンプル | start | D0 | D1 | … | D7 | stop |
|---|---:|---:|---:|---|---:|---:|
| tick | 8 | 24 | 40 | … | 136 | 152 |

- tick 8で1なら、誤検出（glitch）としてidleへ戻る。エラーは出さない。
- stopが1なら受信成功。`rx_valid=1`にして`rx_data`を出し、`rx_ready`で受理されるまで保持する。
- stopが0ならframing error。データを捨て、`frame_error`を1 cycleだけ立てる。その後、線が1に戻るまで次のstartを検出しない。
- 前のデータが受理されていないのに次の受信が成功したら、新しいデータを捨てて前のデータを保持し、`overrun`を1 cycleだけ立てる。
- stopのサンプルの直後から、次のstartを検出できる。
- resetはactive-lowの非同期reset。

Issueに書かれていなかった点として、**前のデータが受理されるcycleと、次の受信が成功するcycleが重なった場合は、新しいデータを受け取り、overrunは立てない**ことにした。そのcycleで場所が空くので、データを捨てる場面が最小になる。

```systemverilog
module uart_rx #(
    parameter int unsigned CLKS_PER_TICK = 54
) (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       rxd,
    output logic       rx_valid,
    input  logic       rx_ready,
    output logic [7:0] rx_data,
    output logic       frame_error,
    output logic       overrun
);
    // ここにRTLを実装する
endmodule
```

## RTL

tickを数えるカウンタは持たず、cycleを直接数えることにした。tick 8は検出から`8 × CLKS_PER_TICK` cycle後、そこから先は`16 × CLKS_PER_TICK` cycleごとになる。サンプル位置がIssueのtickと一致していれば、カウンタの構成は自由である。

```systemverilog
always_ff @ (posedge clk, negedge rst_n) begin
  if (!rst_n) begin
    rxd_2ff <= 2'b11;
  end else begin
    rxd_2ff <= {rxd_2ff[0], rxd};
  end
end
assign rxd_synced = rxd_2ff[1];
```

状態はIDLE、START、DATA、STOP、WAIT_HIGHの5つである。`r_clk_bit_cnt`は次のサンプルまでのcycle数を数え、0になったcycleでサンプルする。

```systemverilog
case (r_state)
  IDLE: begin
    if (!rxd_synced) begin
      r_clk_bit_cnt <= CLKS_PER_TICK * 8 - 1;
      r_state       <= START;
    end
  end
  START: begin
    r_clk_bit_cnt <= r_clk_bit_cnt - 1;
    if (r_clk_bit_cnt == 'h0) begin
      if (!rxd_synced) begin
        r_state       <= DATA;
        r_clk_bit_cnt <= CLKS_PER_TICK * 16 - 1;
        r_rx_cnt      <= 7;
      end else begin
        r_state <= IDLE;   // glitch
      end
    end
  end
  DATA: begin
    r_clk_bit_cnt <= r_clk_bit_cnt - 1;
    if (r_clk_bit_cnt == 'h0) begin
      r_clk_bit_cnt <= CLKS_PER_TICK * 16 - 1;
      r_rx_data     <= {rxd_synced, r_rx_data[7: 1]};
      if (r_rx_cnt != 'h0) begin
        r_rx_cnt <= r_rx_cnt - 'h1;
      end else begin
        r_state <= STOP;
      end
    end
  end
  STOP: begin
    r_clk_bit_cnt <= r_clk_bit_cnt - 1;
    if (r_clk_bit_cnt == 'h0) begin
      r_state <= rxd_synced ? IDLE : WAIT_HIGH;
    end
  end
  WAIT_HIGH: begin
    if (rxd_synced) r_state <= IDLE;
  end
endcase
```

（STOPの遷移は、実際のRTLでは`if`文で書いている。）

`r_rx_data`は、新しいbitを最上位に入れて右へshiftする。8回shiftすると、最初に受けたD0がbit 0に来る。

出力側は、stopをサンプルしたcycleで3つに分ける。

```systemverilog
frame_error <= 1'b0;
overrun     <= 1'b0;
if ((r_state == STOP) & (r_clk_bit_cnt == 'h0)) begin
  if (!rxd_synced) begin
    frame_error <= 1'b1;
    if (rx_valid & rx_ready) begin
      r_rx_out_valid <= 1'b0;
    end
  end else if (rx_valid & !rx_ready) begin
    overrun <= 1'b1;
  end else begin
    r_rx_out_valid <= 1'b1;
    r_rx_out_data  <= r_rx_data;
  end
end else if (rx_valid & rx_ready) begin
  r_rx_out_valid <= 1'b0;
end
```

| stop | 前のデータ | 動作 |
|---|---|---|
| 0 | 問わない | `frame_error`だけ立てる。データには触らない |
| 1 | `rx_valid && !rx_ready` | `overrun`だけ立てる。新しいデータは捨てる |
| 1 | それ以外 | 新しいデータを入れて`rx_valid=1` |

先頭で`frame_error`と`overrun`を0にしておき、立てるcycleだけ後から1を代入する。同じブロックの中では後に書いた`<=`が優先されるので、これで1 cycleのパルスになる。

## 波形で追ってみる

`CLKS_PER_TICK=1`（1 bit = 16 cycle）で、上のRTLをシミュレーションした。最初に4 cycleの短いglitchを入れ、その後`A5`を送り、間を空けずに`3C`を送る。`3C`は、送信側のbaud rateを2%速くしている。

![UART受信器の波形](figures/day45-uart-rx-wave.png)

`rxd_synced`の上の縦線と丸が、サンプルした位置と値である。

**glitchの除去**：左端の短い0でIDLEからSTARTへ移るが、8 cycle後（tick 8）のサンプルでは線が1に戻っている（赤）。誤検出としてIDLEへ戻り、エラーも出さない。

**bitの中央でサンプルする**：本物のstart bitでは、tick 8のサンプルが0なのでDATAへ進む。そこから16 cycleごとに、各bitのちょうど中央でサンプルしている。`r_rx_data`は右へshiftしながら`80`、`40`、`A0`、…と変わり、8回目で`A5`になる。

**2FFの遅れ**：`rxd_synced`は線より2 cycle遅れている。ただ、start bitの立ち下がりも同じだけ遅れて見えるので、サンプル位置とbitの相対的な位置は変わらない。全体が2 cycle後ろへずれるだけである。

**stopの直後に次のstartを検出する**：1つ目のstopをサンプルしたedgeでIDLEに戻り、その数cycle後に2つ目のフレームのstart bitを検出している。2つ目は送信側が2%速いので、stop bitを最後まで待つと、次のstartの立ち下がりに遅れる。

**baud rateのずれ**：2つ目のフレームでは、サンプル位置が少しずつbitの後ろ寄りになっていく。D7のサンプルは、D7からstopへ線が変わる直前にある。ずれがもっと大きいと、隣のbitを読んでしまう。

## 間違えたところ

量が多かったので、まとめて並べる。

**待ち時間が16倍**：`TICK = CLKS_PER_TICK * 16`と定義し、半bitを`TICK * 8`と書いていた。`TICK`は1 tickではなく1 bitの長さなので、半bitのつもりが8 bitになっていた。名前と中身が合っていなかったのが原因である。

**D7を読んでいなかった**：bitカウンタが0でないときだけサンプルしていたので、7 bitしか取り込んでいなかった。

**MSB firstで組み立てていた**：`{r_rx_data[6:0], rxd_synced}`と左へshiftしていたので、`01`を送ると`80`が届いた。

**framing errorの後の待ち方**：最初は、stopが0だとSTOPに留まったままカウンタが回り込み、`16 × CLKS_PER_TICK` cycleごとに線を見直していた。線が1に戻った後のサンプルで「受信成功」になり、捨てたはずのデータが出てきた。次の版では逆にSTOPから必ずIDLEへ戻すようにしたので、break（線が0のまま）の間、IDLEが0を新しいstartとして検出し、`frame_error`が約1フレームごとに立ち続けた。線が1に戻るのを待つ状態（WAIT_HIGH）が必要な理由が、両方向から分かった。

**`frame_error`と`overrun`が1 cycleで戻らない**：最初は0に戻す処理がなく、次は0に戻す2行をstopのサンプルの`if`の中に入れていたので、次のフレームまで1のままだった。

**framing errorで前のデータを消していた**：`r_rx_out_valid <= rxd_synced`と書いていたので、stopが0のときに、まだ受理されていない前のデータが消えていた。

**overrunで新しいデータを入れていた**：前のデータが残っていても新しいデータで上書きし、`overrun <= r_rx_out_valid`で、同じcycleに受理される場合やstopが0の場合にもoverrunを立てていた。一度は、条件に`!r_rx_out_valid`を足して前のデータがある間はstopの処理ごと飛ばしたが、今度はoverrunもframing errorも一度も出なくなった。

**その他**：Day44の信号名（`r_tx_cnt`、`txd`）の消し忘れ、reset分岐の`else`の抜け、`assign`で作っている`rx_valid`への代入、`rx_valid`の打ち間違い。

## 規模を大きくしたときの考察

**bitの中央でサンプルする理由と、許容できる誤差**：送信側と受信側のbaud rateがずれると、サンプル位置はフレームの後ろへ行くほどずれていく。最後のstopのサンプルは、startの立ち下がりから9.5 bit後である。ここでずれが0.5 bitを超えると、隣のbitを読んでしまう。中央でサンプルするのは、前後どちらにずれても0.5 bitの余裕を持つためである。

startの立ち下がりの検出には、線を見る間隔の分だけ不確かさがある。tickごとにしか線を見ない一般的な16倍オーバーサンプリングの構成なら、1 tick（1/16 bit）である。この分を引くと、許容できるずれは`(0.5 - 1/16) / 9.5 ≒ 4.6%`で、送信側と受信側で分け合うと、それぞれ±2%ほどになる。testbenchで±2%を確かめているのはこのためである。

**16倍と8倍**：tickごとに線を見る構成では、8倍にするとstartの検出の不確かさが1/8 bitに増え、許容できるずれは`(0.5 - 1/8) / 9.5 ≒ 3.9%`に減る。今回のようにcycleを直接数える構成では、検出の不確かさは1 cycleなので、tickの倍率はあまり効かない。代わりにカウンタが太くなる。

**2FFの遅れ**：上の波形で見たとおり、startの検出も各bitのサンプルも同じだけ遅れるので、サンプル位置はずれない。遅れるのは、`rx_valid`が出るタイミングだけである。

**多数決サンプリング**：中央の3 tick（7、8、9）で3回サンプルし、2回以上の値を採用すると、線のノイズに強くなる。tickを数える構成なら、tick 7〜9で読むだけで済む。今回のようにcycleを数える構成では、`CLKS_PER_TICK`ずつ離れた3か所で比較してサンプルを溜めることになる。いずれも、bitを確定するタイミングがtick 9に1 tick遅れる。

**framing errorの後に線が1に戻るのを待つ理由**：stopが0だった原因の多くは、break（送信側が線を0に保持する）か、baud rateの大きなずれである。線が0のままIDLEに戻ると、その0を次のstartとして検出し、存在しないフレームを受信してframing errorを出し続ける。今回、実際にこの動作を作ってしまった。

## 最終RTLについて

RTLは[problems/day45/solution.sv](../problems/day45/solution.sv)、testbenchは[problems/day45/tb.sv](../problems/day45/tb.sv)に置いてある。

## まとめと今後の検証

UART受信器は、startの立ち下がりを基準に、bitの中央でサンプルする。受信の流れよりも、framing errorとoverrunのときにデータとフラグをどう扱うかが難しかった。stopをサンプルしたcycleで「stop=0」「前のデータが残っている」「それ以外」の3つに分けると、きれいにまとまった。

**Verilatorのlint（`--lint-only -Wall`）はエラーなしで通した。Issueの仕様をもとに別に作成したself-checking testbenchを、`CLKS_PER_TICK=1, 2, 3, 54`の各3 seed、計12通りで実行し、すべて通った。** testbenchは、受信器のclockとは無関係な実時間で動く送信モデルで線を動かし、全256値、連続フレーム、±2%のbaud rateのずれ、tick 8より短いglitch、framing errorとbreak、overrun、ランダムな`rx_ready`を確認している。前のデータの受理と次の受信の成功が同じcycleに重なる境界も、狙って起こして確かめた。`rxd`が2FFを通っていること、2段目だけを使っていることは、RTLを読んで確認した。
