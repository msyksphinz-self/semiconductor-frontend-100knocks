# 半導体フロントエンド設計100本ノック (46) SPI Master (mode 0 / mode 3)

半導体フロントエンド設計100本ノック、第46問。

今回はSPIのmasterを設計してみた。masterがclock（SCLK）を出し、MOSIで送信、MISOで受信を同時に行う全二重のシリアルバスである。

SPIには4つのmodeがあるが、そもそもmodeが何を意味するのかがよく分かっていなかった。今回はそこから整理し、mode 0とmode 3の両方に対応するmasterを作った。mode 0の動きは早めにできたが、転送の最後の1半周期の扱いと、mode 3への対応で何度も直した。

課題の詳細は[Day46 Issue](https://github.com/msyksphinz-self/semiconductor-frontend-100knocks/issues/46)。

## SPIのmodeとは

SPIのmodeは、**SCLKのidle中のレベル（CPOL）** と、**どちらのedgeでデータを取り込むか（CPHA）** の組み合わせである。2 bitなので4種類ある。

| mode | CPOL（idleのSCLK） | CPHA（取り込むedge） | 取り込み | 変化 |
|---|---|---|---|---|
| 0 | 0 | 0（1つ目のedge） | 立ち上がり | 立ち下がり |
| 1 | 0 | 1（2つ目のedge） | 立ち下がり | 立ち上がり |
| 2 | 1 | 0（1つ目のedge） | 立ち下がり | 立ち上がり |
| 3 | 1 | 1（2つ目のedge） | 立ち上がり | 立ち下がり |

CPHA=0は1つ目のedgeで取り込むので、最初のbitはCSが下がった時点で線に出ていなければならない。CPHA=1は2つ目のedgeで取り込むので、最初のbitは1つ目のedgeで出せばよい。

SPIにはI2Cのような正式な規格書がなく、Motorolaが最初に作ったものを各社がまねて広まった。slaveのICごとに、内部の作りに合わせて都合のよいmodeが選ばれてきたので、masterは接続するslaveのmodeに合わせる必要がある。

mode 0は「idleがLowで、1つ目のedge（立ち上がり）で取り込む」、mode 3は「idleがHighで、2つ目のedge（立ち下がりの次の立ち上がり）で取り込む」である。言い方は違うが、どちらも**立ち上がりで取り込み、立ち下がりで変える**。実際のICでもmode 0とmode 3に両方対応しているものが多く、CSが下がったときのSCLKのレベルを見てmodeを判断する。今回のIssueがこの2つを扱うのも、取り込みの回路を共通にできるからである。

## 今回の問題

### 仕様

- 1転送は8 bit、MSB first、全二重。
- SCLKの半周期が`CLK_DIV` cycle。以下`T = CLK_DIV`とする。
- `mode3=0`がmode 0、`mode3=1`がmode 3。転送中には変わらない前提。
- どちらのmodeでも、SCLKの立ち上がりでMISOを取り込み、立ち下がりでMOSIを変える。
- `start_valid && start_ready`で`tx_data`を取り込む。受理の次のcycleを`t=0`とし、`t=0`で`cs_n=0`、`mosi=D7`。
- MISOは、`sclk`のFFが1に変わるのと同じposedgeで取り込む。2FFは通さない。
- `t=17T`で`cs_n=1`に戻し、`rx_valid=1`を1 cycle出す。このcycleから`start_ready=1`。`rx_data`は次の転送の完了まで保持する。
- `sclk`、`mosi`、`cs_n`はFFから直接出力する。idle中の`mosi`は0。
- resetはactive-lowの非同期reset。`cs_n=1`、`start_ready=1`。

| 動作 | mode 0 | mode 3 |
|---|---|---|
| idle中のSCLK | 0 | 1 |
| 立ち上がり（k=0..7） | `t=(2k+1)T` | `t=(2k+2)T` |
| 立ち下がり（k=0..7） | `t=(2k+2)T` | `t=(2k+1)T` |
| MOSIを`D[7-k]`へ変える（k=1..7） | `t=2kT` | `t=(2k+1)T` |

Issueでは「resetで`sclk`はidle値」となっていたが、idle値は`mode3`入力で変わる。reset中も厳密に`mode3`に合わせるには、非同期resetの値を入力で決めるFFが必要になり、合成やタイミング検証で扱いにくい。そこで、**reset中の`sclk`は固定値（0）でよく、reset解除後の最初のclockから`mode3`になればよい**ことにした。

```systemverilog
module spi_master #(
    parameter int unsigned CLK_DIV = 4
) (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       mode3,
    input  logic       start_valid,
    output logic       start_ready,
    input  logic [7:0] tx_data,
    output logic       rx_valid,
    output logic [7:0] rx_data,
    output logic       sclk,
    output logic       mosi,
    input  logic       miso,
    output logic       cs_n
);
    // ここにRTLを実装する
endmodule
```

## タイミングを図にする

Issueの表だけではSCLK、MOSI、MISOの関係が分かりにくかったので、表どおりの理想の波形を描いた。横軸の目盛り1つが`T`である。

![SPI mode 0 / mode 3のタイミング](figures/day46-spi-timing.png)

緑の実線がSCLKの立ち上がりで、masterはMISOを、slaveはMOSIを取り込む。オレンジの破線が立ち下がりで、masterはMOSIを、slaveはMISOを次のbitに変える。どのbitも、変わってから`T`後に取り込まれ、取り込まれてから`T`後に次のbitに変わる。変えるedgeと取り込むedgeを分けているのは、setup時間とhold時間を半周期ずつ確保するためである。

図から分かることがいくつかある。

- **mode 0の最後**：8回目の立ち上がりは`t=15T`で、`t=16T`の最後の立ち下がりではもう何も変えない。MOSIはD0のまま`t=17T`まで残る。
- **`t=17T`はSCLKのedgeではない**：転送の終わりで、`cs_n=1`、`rx_valid=1`、`mosi=0`になる。
- **mode 3**：`t=T`にmode 0にはない最初の立ち下がりがあり、slaveはここでMISOにD7を出す。それ以降はmode 0を`T`右にずらした形で、8回目の立ち上がりは`t=16T`になる。

## RTL

mode 3を「mode 0を`T`遅らせたもの」として扱うことにした。mode 3では最初の`T` cycleを`S_MODE3`で待ってSCLKを下げ、その後は`S_DATA`でmode 0と同じ流れに入る。

```systemverilog
S_IDLE: begin
  rx_valid <= 1'b0;
  mosi     <= 1'b0;
  r_mode3  <= mode3;
  sclk     <= r_mode3;
  if (start_valid & start_ready) begin
    r_tx_data <= {tx_data[6: 0], tx_data[0]};
    if (r_mode3) begin
      r_state <= S_MODE3;
    end else begin
      r_state <= S_DATA;
    end
    r_clk_div_cnt   <= CLK_DIV - 1;
    mosi            <= tx_data[7];
    r_data_trns_cnt <= 'h0;
    start_ready     <= 1'b0;
    cs_n            <= 1'b0;
  end
end
S_MODE3: begin
  r_clk_div_cnt <= r_clk_div_cnt - 'h1;
  if (r_clk_div_cnt == 'h0) begin
    sclk          <= !sclk;
    r_state       <= S_DATA;
    r_clk_div_cnt <= CLK_DIV - 1;
  end
end
S_DATA: begin
  r_clk_div_cnt <= r_clk_div_cnt - 'h1;
  if (r_clk_div_cnt == 'h0) begin
    r_clk_div_cnt <= CLK_DIV - 1;
    if (sclk) begin // 1 to 0: change new value
      if (r_mode3 && (r_data_trns_cnt == 7)) begin
        // mode 3の終わり (t=17T)
        mosi          <= 1'b0;
        cs_n          <= 1'b1;
        start_ready   <= 1'b1;
        r_state       <= S_IDLE;
        r_rx_fin_data <= r_rx_data;
        rx_valid      <= 1'b1;
      end else begin
        sclk            <= !sclk;
        mosi            <= r_tx_data[7];
        r_tx_data       <= {r_tx_data[6: 0], 1'b0};
        r_data_trns_cnt <= r_data_trns_cnt + 'h1;
      end
    end else begin // 0 to 1: get MISO
      if (r_data_trns_cnt == 8) begin
        // mode 0の終わり (t=17T)
        mosi          <= 1'b0;
        cs_n          <= 1'b1;
        start_ready   <= 1'b1;
        r_state       <= S_IDLE;
        r_rx_fin_data <= r_rx_data;
        rx_valid      <= 1'b1;
      end else begin
        sclk      <= !sclk;
        r_rx_data <= {r_rx_data[6: 0], miso};
      end
    end
  end
end
```

`r_data_trns_cnt`は立ち下がりの回数である。mode 0では8回目の立ち下がり（`t=16T`）の`T`後が終わりなので、立ち上がりの側で`== 8`を見る。mode 3では7回目の立ち下がり（`t=15T`）、8回目の立ち上がり（`t=16T`）の`T`後が終わりで、そのときは`sclk=1`なので立ち下がりの側で`== 7`を見る。

`r_tx_data`には、D7を出した残りの`{D6..D0}`と、最後の詰め物として`D0`をもう一度入れている。mode 0の8回目の立ち下がりでは`r_tx_data[7]`（= 詰め物のD0）を出すので、MOSIは見かけ上変わらない。「8回目では変えない」という意図をコードに書く方が読みやすいが、動作は同じである。

`rx_data`は、受信用のshift register（`r_rx_data`）とは別のFF（`r_rx_fin_data`）にした。shift registerをそのまま出すと、次の転送の途中で値が変わってしまう。

## 波形で追ってみる

上のRTLを`CLK_DIV=2`でシミュレーションした。`tx_data=8'hA5`を送り、slaveのモデルは`8'h3C`を返す。

![SPI masterのシミュレーション波形](figures/day46-spi-master-wave.png)

緑の縦線がSCLKの立ち上がりで、丸が取り込まれた値である。MOSIは`1,0,1,0,0,1,0,1`（`A5`）、MISOは`0,0,1,1,1,1,0,0`（`3C`）が取り込まれ、どちらのmodeでも`t=17T`で`rx_data=3C`、`rx_valid=1`になっている。

mode 3では、`t=T`の最初の立ち下がりでslaveがMISOに最初のbitを出し、そこから先の立ち上がりがmode 0より`T`ずつ遅れていることが分かる。`cs_n`が上がるタイミングは、どちらも`t=17T`で同じである。

## 間違えたところ

**MOSIが1 bit遅れていた**：受理のときに`mosi <= tx_data[7]`を出したのに、`r_tx_data`にはシフトしていない`tx_data`を入れていた。最初の立ち下がりでもう一度D7を出し、以降が1 bitずつ遅れた。次に`r_tx_data <= tx_data[6:0]`と書いたときは、7 bitを8 bitに入れたので上に0が足され、2 bit目が0になった。

**転送の終わり**：一番手間取ったところである。
- 最初は8回目の立ち下がり（`t=16T`）で`cs_n=1`にしていて、`T`早かった。
- 次は終わりの判定を立ち上がり側に入れたが、同じedgeでSCLKが反転して1になり、MISOも9回目を取り込んでしまった。`t=17T`はSCLKのedgeではない、ということを図で確認して直した。
- 途中で`r_state <= S_IDLE`と`rx_valid <= 1'b1`を消してしまい、IDLEに戻らなくなったこともあった。

**`rx_data`がshift registerそのもの**：上で書いたとおり。

**mode 3**：
- idle中に`sclk <= r_mode3`と書くつもりで、`mosi <= r_mode3`と書いていた。
- 受理のときに`sclk`を0にしていた。mode 3では`t=T`まで1のまま。
- `S_MODE3`から抜けるときにカウンタを再設定していなかったので、カウンタが0から最大値に回り込み、最初の立ち上がりが遅れた。
- mode 3の終わりの`t=17T`は`sclk=1`なので立ち下がりの枝に来る。そこに終わりの判定がなく、一度は分岐だけ作って中身が空だった。

**その他**：enumの末尾のカンマ、enumの名前の間違い（`IDLE`と`S_IDLE`）、幅のない`'b0`の連結、`1'1`の打ち間違い、resetしていないFF、`CLK_DIV=1`でカウンタの幅が0になる`$clog2(CLK_DIV)`。

## 規模を大きくしたときの考察

**変えるedgeと取り込むedgeを分ける理由**：上の図のとおり、変えてから取り込むまで、取り込んでから変えるまでが、それぞれ半周期ずつ空く。受け取る側のsetupとholdを、配線の遅延にかかわらず半周期ずつ確保できる。

**SCLKをFFで作り、clockとして使わない理由**：master自身は`clk`だけで動いていて、SCLKは`clk`のFFから出るただのデータ信号である。SCLKをmasterの中でclockとして使うと、`clk`との間で新しいclock domainができ、clockを分周・gateする扱いの難しい回路になる。今回は「`sclk`のFFが1になるのと同じ`clk`のedgeでMISOを取り込む」ので、取り込みも`clk`のdomainの中で閉じている。SCLKをFFから直接出すのは、glitchのないきれいな波形をslaveに渡すためでもある。

**高速時のMISOの往復遅延**：MISOは、SCLKの立ち下がりがslaveに届き、slaveが反応して、その変化がmasterに戻るまで遅れる。masterが取り込むのは半周期後の立ち上がりなので、この往復の遅延とmasterのsetup時間の合計が、半周期（`CLK_DIV`が1なら`clk`の1周期）に収まっている必要がある。MOSIはSCLKと一緒にmasterから出るので、速度の限界を決めるのはたいていMISOの側である。速度を上げたい場合は、MISOを取り込むタイミングを遅らせる（例えば次の立ち下がりで取り込む）機能を入れることになる。

**CPOLとCPHAを独立に設定する場合**：CPOLはSCLKのidleレベルなので、SCLKを反転するだけで済む。CPHAは「1つ目と2つ目のどちらのedgeで取り込むか」で、mode 1とmode 2では立ち下がりで取り込むことになる。今回の作りのように「立ち上がりで取り込む」と決め打ちにせず、「SCLKを反転した回数が奇数か偶数か」で取り込みと変化を決める形にすると、4つのmodeを同じ流れで書ける。

## 最終RTLについて

RTLは[problems/day46/solution.sv](../problems/day46/solution.sv)、testbenchは[problems/day46/tb.sv](../problems/day46/tb.sv)に置いてある。

## まとめと今後の検証

SPIのmodeは、SCLKのidleレベル（CPOL）と、取り込むedge（CPHA）の組み合わせである。mode 0とmode 3はどちらも立ち上がりで取り込むので、1つの回路で両方に対応できる。mode 3はmode 0を`T`遅らせた形になり、終わりの`t=17T`だけはどちらも同じである。

**Verilatorのlint（`--lint-only -Wall`）はエラーなしで通した。Issueの仕様をもとに別に作成したself-checking testbenchを、`CLK_DIV=1, 2, 3, 4, 7`の各3 seed、計15通りで実行し、すべて通った。** 各回で全256×256の組み合わせをmode 0とmode 3の両方で転送している。testbenchは、Issueの表を一般化したcycle単位のモデルで`cs_n`、`sclk`、`mosi`、`start_ready`、`rx_valid`、`rx_data`を全cycle照合し、独立したSPI slaveのモデルで全二重のデータを確かめている。連続転送、転送中の`start_valid`、転送途中のresetも確認した。`sclk`、`mosi`、`cs_n`がFFから直接出ていることは、RTLを読んで確認した。
