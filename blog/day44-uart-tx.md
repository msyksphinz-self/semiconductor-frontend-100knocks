# 半導体フロントエンド設計100本ノック (44) UART Transmitter (8N1)

半導体フロントエンド設計100本ノック、第44問。

今回はUARTの送信器を設計してみた。1 byteのデータを、start bit、data 8 bit、stop bitの順に、1本の信号線へ送り出す回路である。baud rateを作るカウンタ、bitの位置を数えるカウンタ、FSMを組み合わせる。

FSMの構成とフレームの長さは最初から合っていた。つまずいたのは、bitを送る順番と、`txd`をFFから出すことの2点だった。

課題の詳細は[Day44 Issue](https://github.com/msyksphinz-self/semiconductor-frontend-100knocks/issues/44)。

## 今回の問題：8N1のUART送信器

### 仕様

- フレーム形式は8N1：start bit 1個（0）、data 8 bit（**LSB first**）、parityなし、stop bit 1個（1）。
- 1 bitの長さは`CLKS_PER_BIT` cycle。`CLKS_PER_BIT >= 2`。デフォルトは16。
- `tx_valid && tx_ready`のposedgeで`tx_data`を内部に取り込む。受理後に`tx_data`が変わっても、送信内容は変わらない。
- `tx_ready`はidleのときだけ1。
- 受理の次のcycleからstart bitを出し、ちょうど`10 × CLKS_PER_BIT` cycleでフレームを送る。
- フレームの次のcycleに`tx_ready=1`へ戻る。連続して送る場合、フレームの間に1 cycleのidle（`txd=1`）が入る。
- `txd`は**FFから直接出力**する。idle中は1。
- resetはactive-lowの非同期reset。resetで`txd=1`、`tx_ready=1`。送信中のフレームは破棄する。

```systemverilog
module uart_tx #(
    parameter int unsigned CLKS_PER_BIT = 16
) (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       tx_valid,
    output logic       tx_ready,
    input  logic [7:0] tx_data,
    output logic       txd
);
    // ここにRTLを実装する
endmodule
```

## RTL

状態は`IDLE`、`START`、`DATA`、`STOP`の4つにした。`r_clk_cnt`は1 bitの長さを数えるカウンタで、`CLKS_PER_BIT-1`から0まで数える。`r_tx_cnt`は、いま何bit目のdataを送っているかを表す。

```systemverilog
assign tx_ready = r_state == IDLE;

always_ff @ (posedge clk, negedge rst_n) begin
  if (!rst_n) begin
    r_state   <= IDLE;
    r_tx_cnt  <= 'h0;
    r_clk_cnt <= 'h0;
    txd       <= 1'b1;
  end else begin
    case (r_state)
      IDLE: begin
        if (tx_valid) begin
          r_state   <= START;
          r_tx_data <= tx_data;
          r_clk_cnt <= CLKS_PER_BIT - 1;
          txd       <= 1'b0; // START-bit
        end
      end
      START: begin
        if (r_clk_cnt == 'h0) begin
          r_state   <= DATA;
          r_clk_cnt <= CLKS_PER_BIT - 1;
          r_tx_cnt  <= 0;
          txd       <= r_tx_data[0]; // D0
        end else begin
          r_clk_cnt <= r_clk_cnt - 1;
        end
      end
      DATA: begin
        if (r_clk_cnt == 'h0) begin
          r_clk_cnt <= CLKS_PER_BIT - 1;
          if (r_tx_cnt == 7) begin
            r_state <= STOP;
            txd     <= 1'b1; // STOP-bit
          end else begin
            r_clk_cnt <= CLKS_PER_BIT - 1;
            r_tx_cnt  <= r_tx_cnt + 'h1;
            txd       <= r_tx_data[r_tx_cnt + 1]; // Dn
          end
        end else begin
          r_clk_cnt <= r_clk_cnt - 1;
        end
      end
      STOP: begin
        if (r_clk_cnt == 'h0) begin
          r_state <= IDLE;
          txd     <= 1'b1;
        end else begin
          r_clk_cnt <= r_clk_cnt - 1;
        end
      end
      default: begin
        r_state <= IDLE;
      end
    endcase
  end
end
```

start、8 bitのdata、stopがそれぞれ`CLKS_PER_BIT` cycleなので、フレーム全体で`10 × CLKS_PER_BIT` cycleになる。

## 波形で追ってみる

Issueの例と同じ`CLKS_PER_BIT=4`、`tx_data=8'hA5`を、上のRTLでシミュレーションした。受理した直後に`tx_data`を`8'h3C`へ変え、`tx_valid`は1のまま保持している。

![UART送信器の波形](figures/day44-uart-tx-wave.png)

`8'hA5 = 1010_0101`なので、LSBから`1,0,1,0,0,1,0,1`の順に出る。下の赤い文字が各bitの区間である。

| 印 | 起きていること |
|---|---|
| A | cycle 0の終わりのedgeで`A5`を受理する。同じedgeで`txd <= 0`となり、cycle 1からstart bitが出る |
| （A〜B） | cycle 1〜40の40 cycleがフレーム。`tx_data`は`3C`に変わっているが、送られるのは取り込んだ`A5`のまま。`tx_valid=1`のままでも、`tx_ready=0`なので受理されない |
| B | cycle 41で`tx_ready=1`に戻る。`txd=1`のidleがこの1 cycleだけ入る |
| C | cycle 41の終わりのedgeで、待っていた`3C`を受理する。cycle 42から次のstart bitが出る |

Issueの期待動作の表と、全cycleで一致している。

## `txd`をFFから出す

最初の版では、`txd`をstateとbit位置のmuxから組合せで作っていた。

```systemverilog
always_comb begin
  case (r_state)
    IDLE   : txd = 1'b1;
    START  : txd = 1'b0;
    DATA   : txd = r_tx_data[r_tx_cnt];
    STOP   : txd = 1'b1;
  endcase
end
```

値もタイミングも合っていて、testbenchは全条件で通った。しかし、edgeで`r_state`や`r_tx_cnt`が切り替わると、複数のFFの出力が少しずつずれてmuxに届くので、`txd`に一瞬glitchが出ることがある。

`txd`はchipの外へ出る線で、相手のUART受信器は**自分のclockで**この線をサンプルする。つまりclock domainをまたぐ信号なので、glitchがそのまま相手に見えてしまう。Day41で`gray`をFFから出したのと同じ理由である。

FFにするときのポイントは、**次のcycleに出す値をFFに入れる**ことである。

- 受理したedgeでは、次に出すのはstart bitなので`txd <= 0`。
- STARTの終わりでは、次に出すのはD0なので`txd <= r_tx_data[0]`。
- DATAの切り替わりでは、`r_tx_cnt`はまだ増える前なので、次に出すのは`r_tx_data[r_tx_cnt + 1]`。
- DATAの終わりではstop bitの1、STOPの終わりではidleの1。

こうすると、組合せで出していたときと同じタイミングで値が出る。シミュレーションではglitchが起きないので、組合せでもFFでもtestbenchの結果は変わらない。ここはRTLを読んで確認するしかない。

## 間違えたところ

**MSB firstで送っていた**：`r_tx_cnt`を7から減らしていたので、`tx_data[7]`から順に出ていた。UARTはLSB firstである。

**`tx_ready`が逆**：`assign tx_ready = r_state != IDLE;`と書いていて、送信中に1、idleで0になっていた。

**`txd`が組合せ**：上で書いたとおり。

**`txd`のresetを忘れた**：FFにしたときに、resetの分岐に`txd`を入れ忘れた。reset後の`txd`が不定になり、シミュレーションでは0になった。UARTの線では0がstart bitなので、reset中に`txd=0`が出ると、相手は「フレームが始まった」と判断して存在しないデータを受け取ってしまう。

**`endcase`がなかった**：`always_comb`の`case`を`end`で閉じていて、文法エラーになった。

**ポート名**：`i_clk`、`o_txd`のように接頭辞を付けていて、Issueのテンプレートと名前が違っていた。

## 規模を大きくしたときの考察

**カウンタの幅**：`r_clk_cnt`は`$clog2(CLKS_PER_BIT)` bitで、`CLKS_PER_BIT-1`まで入れば足りる。今回は`CLKS_PER_BIT-1`をloadして0まで減らす形なので、`CLKS_PER_BIT`が2のべき乗でなくても、wrapを気にする必要がない。上に数える形にすると、`CLKS_PER_BIT-1`との比較が必要になる。bitの位置は0〜7なので3 bitで足りる。

lintでは、`CLKS_PER_BIT - 1`（32 bitの`int`）を`r_clk_cnt`に代入するところで`WIDTHTRUNC`の警告が出る。値は必ず収まるので動作には影響しないが、`CW'(CLKS_PER_BIT - 1)`のように幅を明示すれば消える。

**100 MHzで115200 baud**：`CLKS_PER_BIT = 100,000,000 / 115,200 = 868.06`なので868にする。実際のbaud rateは`100,000,000 / 868 = 115,207`で、誤差は約+0.006%である。UARTは受信側がbitの中央でサンプルするので、送信側と受信側の誤差の合計が数%以内なら受信できる。この誤差なら問題ない。

**shift registerとindexのmux**：今回は`r_tx_data[r_tx_cnt + 1]`と、bitの位置で8:1のmuxを使っている。shift registerにすると、`r_tx_data`を毎回1 bit右へshiftして最下位bitを出すだけなので、muxが不要になる。FFの数は同じで、shiftする配線が増える代わりにmuxが消える。bitの数を数えるカウンタは、shift registerの上に番兵のbitを置けば省くこともできる。

**受理と同時に次のフレームを始める**：今の構成では、STOPからIDLEへ戻る1 cycleが必ず入る。これをなくすには、STOPの最後のcycleでも`tx_ready=1`にし、そこで受理したらIDLEを経由せずにSTARTへ入る。`tx_ready`がstateと`r_clk_cnt`の両方から決まるようになるが、どちらもFFなので、入力から`tx_ready`への組合せパスはできない。

## 最終RTLについて

RTLは[problems/day44/solution.sv](../problems/day44/solution.sv)、testbenchは[problems/day44/tb.sv](../problems/day44/tb.sv)に置いてある。

## まとめと今後の検証

UART送信器は、bitの長さを数えるカウンタと、bitの位置を数えるカウンタを持つFSMで作れる。今回の主なポイントはLSB firstで送ることと、`txd`をFFから出すことだった。FFにするときは、次のcycleに出す値をFFに入れる。

**Verilatorのlint（`--lint-only -Wall`）はエラーなしで通した。Issueの仕様をもとに別に作成したself-checking testbenchを、`CLKS_PER_BIT=2, 3, 4, 16, 868`の各3 seed、計15通りで実行し、すべて通った。** testbenchは、Issueの期待動作の表を一般化したcycle単位のモデルで`tx_ready`と`txd`を全cycle照合し、さらに`txd`だけからbyteを復元する独立した受信モデルでデータを確かめている。確認したのは、clockなしの非同期reset、`8'h00` / `8'hFF` / `8'h55` / `8'hAA` / `8'hA5`とランダムなデータ、受理後の`tx_data`の変更、送信中に`tx_valid=1`を保持したとき、連続送信、フレーム途中のresetである。`txd`がFFから出ていることは、RTLを読んで確認した。
