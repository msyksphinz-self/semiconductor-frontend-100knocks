# 半導体フロントエンド設計100本ノック (61) I2C Master

半導体フロントエンド設計100本ノック、第61問。

[Day46](day46-spi-master.md)ではSPIのmasterを作った。SPIでは、masterが出した値がそのまま線の値になる。I2Cはそうではない。SCLとSDAの2本を全員で共有し、誰でも線を0に引ける。そのため、自分が何を出したかと、線がいまどうなっているかを、分けて考える必要がある。

今回は、1 byteを読み書きするI2C masterを作った。

課題の詳細は[Day61 Issue](https://github.com/msyksphinz-self/semiconductor-frontend-100knocks/issues/61)。

## 今回の問題

### 仕様

- 線は**オープンドレイン**で、できるのは0に引く（`oe=1`）か、手を離す（`oe=0`）かだけ。誰も引いていなければ1になる。
- 転送はsymbolの列で、1 symbolは4 phase、1 phaseは`QDIV` cycle。
- 書き込みは、START、address 7 bit + `0`、ACK、data 8 bit、ACK、STOP。読み出しは、R/W bitが`1`になり、最後のACKの代わりにmasterがNACKを返す。bitはMSB first。
- addressがNACKなら、dataを送らずにSTOPへ進む。
- **clock stretching**：slaveは、SCLを0に引いたままにしてmasterを待たせることができる。
- `sda_in`は、phase 2の最初のcycleで取り込む。

symbolごとの出力は次のとおり。`d`は送るbitの反転である。

| symbol | 出力 | phase 0 | 1 | 2 | 3 |
|---|---|---|---|---|---|
| START | `scl_oe` / `sda_oe` | 0 / 0 | 0 / 0 | 0 / 1 | 1 / 1 |
| data、ACK | `scl_oe` / `sda_oe` | 1 / d | 0 / d | 0 / d | 1 / d |
| STOP | `scl_oe` / `sda_oe` | 1 / 1 | 0 / 1 | 0 / 0 | 0 / 0 |

dataのSDAは、SCLが0の間にだけ変える。SCLが1の間にSDAが動くと、立ち下がりはSTART、立ち上がりはSTOPという別の意味になるからである。phase 3でSCLを下げてもまだSDAを動かさないのは、2本を同時に変えると、どちらが先に届くか分からないためである。

## 3段のカウンタ

phaseの中のcycle、symbolの中のphase、何bit目か、の3段のカウンタで進める。状態は`IDLE`、`START`、`ADDRESS`、`ADDR_ACK`、`DATA`、`DATA_ACK`、`STOP`の7つで、どの状態もsymbolの最後のcycleでだけ次へ移る。

出力は、状態とphaseから決まる。`ADDRESS`と`DATA`は次のようになった。

```systemverilog
ADDRESS: begin
  scl_oe = (r_phase_cnt == 0) || (r_phase_cnt == 3);
  sda_oe = r_symbol_cnt == 7 ? r_rw : ~r_addr[6 - r_symbol_cnt];
end
```

```systemverilog
DATA: begin
  scl_oe = (r_phase_cnt == 0) || (r_phase_cnt == 3);
  sda_oe = r_rw ? ~r_data[7 - r_symbol_cnt] : 1'b0;
end
```

`r_rw`は書き込みで1になる。線に流すbitは書き込みが0なので、反転すると`r_rw`そのものになる。読み出しのdataとACKは相手が送る番なので、`sda_oe=0`で手を離す。

## clock stretching

masterがSCLから手を離しても、slaveが引いていれば線は0のままである。だから、`scl_oe`ではなく`scl_in`を見て、1になるまで待つ。

```systemverilog
assign w_stall = (r_state != IDLE) & (r_state != START) & (r_phase_cnt == 1) & !scl_in;
```

`w_stall=1`の間は、カウンタも状態も止める。止める場所はこの1か所だけで、状態ごとに待つ処理を書く必要はない。

次の図は、`QDIV=4`で`0x50`から`0x53`を読んだときの一部である。slaveは、addressのACKのところでSCLを引き続けている。

![読み出しの途中のclock stretching](figures/day61-i2c-wave.png)

masterはphase 1でSCLから手を離したが、線は上がらない。その間の13 cycle、カウンタは止まる。slaveが手を離すとSCLが上がり、そこからphase 1を`QDIV` cycle数え直す。`master sda_oe`はずっと0で、SDAを動かしているのはslaveだけである。黒い丸が`sda_in`を取り込むところになる。

## 間違えたところ

直した間違いのうち4つと、stretchingがない場合を、1つずつ最終RTLに入れて動かしてみた。slaveは番地`0x50`にだけ応答する。

| 最終RTLに入れた間違い | 動かした命令 | 正しい結果 | 間違えた結果 |
|---|---|---|---|
| addressのACKで、masterがSDAを0に引く | いない番地`0x51`を読む | `nack=1` | `nack=0`、`rdata=0xFF` |
| 読み出しのdataで、masterがSDAを0に引く | `0x3C`を読む | `0x3C` | `0x00` |
| NACKを見たcycleでSTOPへ移る | `0x51`へ書く | STOPが1回 | STOPが**0回** |
| 読み出しdataを逆向きにshiftする | `0x01`を読む | `0x01` | `0x80` |
| SCLを待たない | stretching付きで`0x3C`を読む | `0x3C` | `0x3E`、`nack=0` |

**相手の番に0を引く**：オープンドレインでは、1人でも引けば線は0になる。ACKは0なので、masterが引くと自分で自分に返事をしたことになる。いないslaveから、`0xFF`を正常に読めたように見えてしまう。

**すぐSTOPへ移る**：NACKが分かるのはphase 2である。そこで状態だけを`STOP`に変えると、phaseは2のままなので、`STOP`のphase 0と1を飛ばす。SDAを一度も0に引かないので、STOPの条件である立ち上がりも作れない。masterは終わったつもりなのに、バスにはSTOPが流れない。直した版では、phase 2では結果を`r_nack`に覚えるだけにして、行き先はsymbolの最後で選ぶ。

**逆向きのshift**：MSB firstで届くので、下から入れて左へ送る。

```systemverilog
r_data <= {r_data[ 6: 0], sda_in};
```

これを`{sda_in, r_data[7:1]}`と書くと、bitの順番が反転する。やっかいなのは、Issueの例の`0x3C`が左右対称で、反転しても同じ値になることである。8 bitの値のうち16個がこれに当たる。1つの例が合っただけでは、順番が正しいとは言えない。

**SCLを待たない**：slaveがまだ準備できていないのに読んでしまい、値が化ける。それでも`nack=0`なので、エラーとしては見えない。

## 考察

**SCLが戻ってこないとき**：slaveが故障してSCLを引き続けると、このmasterは永久に待つ。実際に使うなら、待ったcycleを数えて、上限を超えたらエラーを返すtimeoutが要る。ただし、masterにはslaveの手を離させる方法がないので、復旧にはslaveのresetなどが必要になる。

**repeated start**：STOPを出さずに、次のSTARTを出す転送である。今のSTARTは、両方の線が1の状態から始まる前提で作っている。dataの後はSCLが0なので、SDA、SCLの順に手を離して、両方を1に戻す手順を足す必要がある。

**multi-master**：2つのmasterが同時に送ると、0を出した方が線を決める。手を離したのに`sda_in=0`だったら、他のmasterに負けたと判断して、すぐに両方の線から手を離す。ここでも、出した値と線の値を比べることが基本になる。

## 最終RTLについて

RTLは[problems/day61/solution.sv](../problems/day61/solution.sv)、testbenchは[problems/day61/tb.sv](../problems/day61/tb.sv)に置いてある。

## まとめ

I2Cでは、1を出すのではなく、手を離す。相手の番では必ず手を離し、SCLは自分が離したかではなく、線が実際に1になったかを見て進む。

**Verilatorのlint（`--lint-only -Wall`）はエラーなしで通した。Issueの仕様をもとに別に作成したself-checking testbenchを、`QDIV=2, 4, 5`でそれぞれ8 seed実行し、すべて通った。** 全cycleの出力をモデルと比べ、SCLとSDAの線だけを見て動くslaveともつないで、読み書き、addressとdataのNACK、STOPを含むclock stretching、転送途中のresetを確認した。
