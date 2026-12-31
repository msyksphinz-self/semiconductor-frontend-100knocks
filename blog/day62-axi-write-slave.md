# 半導体フロントエンド設計100本ノック (62) AXI4 Write Slave (INCR burst)

半導体フロントエンド設計100本ノック、第62問。

[Day56](day56-axil-regs.md)のAXI4-Liteは、1つのaddressに1つのデータだった。AXI4では、1つのaddressに続けて複数のデータが届く。これをburst、1つ1つのデータをbeatと呼ぶ。[Day40](day40-axi-burst-addr-gen.md)ではburstを出す側のaddressを作ったので、今回は受ける側を作る。

正しいburstを受けるだけなら、カウンタが1つあれば足りる。考えることが多いのは、間違ったburstが来たときである。

課題の詳細は[Day62 Issue](https://github.com/msyksphinz-self/semiconductor-frontend-100knocks/issues/62)。

## 今回の問題

### 仕様

- データ幅は32 bit。burstの長さは`awlen + 1` beatで、1〜256。
- burstは1件ずつ、AW、W、Bの順に処理する。Wを受理するのは、AWを受理した次のcycleから。
- Wを受理したcycleに、memoryの書き込みportへ組合せで出す。memoryは必ず受け取れる。
- burstの終わりは、`wlast`ではなく**beat数**で決める。
- 最後のbeatの次のcycleに`bvalid=1`とし、`bready`まで`bid`と`bresp`を保持する。
- resetはactive-lowの非同期reset。

エラーは2種類ある。どちらも応答はSLVERRだが、memoryに書くかどうかが違う。

| エラー | Wの受け取り | memoryへの書き込み |
|---|---|---|
| 対応していない`awburst`か`awsize` | 全beat | しない |
| `wlast`の位置が違う | 全beat | 通常どおり |

対応するのは、INCR（`awburst=2'b01`）で、1 beatが4 byte（`awsize=3'b010`）のburstだけである。`awsize`はbyte数そのものではなく、`2^awsize` byteを表す。

## データは貯めない

状態は、AWを待つ`IDLE`、Wを待つ`GET_W`、Bを返す`PUT_B`の3つを使う。`awready`、`wready`、`bvalid`は、それぞれの状態にいるかどうかだけで決まる。

memoryが必ず受け取れるので、データを貯める必要はない。

```systemverilog
assign mem_we    = r_state == GET_W & s_wvalid & s_wready & !r_illegal;
assign mem_addr  = r_base_addr;
assign mem_wdata = s_wdata;
assign mem_wstrb = s_wstrb;
```

`r_illegal`は、対応していないburstを示す。AWを受理するときに決まるので、最初のbeatから書き込みを止められる。

Wを受理するたびに、addressとbeat数を1つ進める。

```systemverilog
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
```

`wlast`の検査は、「いまが最後のbeatか」との比較1つで済む。早すぎる場合も、最後にない場合も、これで見つかる。

次の図は、`awaddr=0x100, awlen=3`のburstで、2 beat目にも間違って`wlast=1`が付いている例である。

![wlastが早すぎるburst](figures/day62-axi-write-wave.png)

cycle 2で間違いが見つかり、次のcycleから`r_wlast_err`が1になる。それでも、残りの2 beatは受け取って、`0x42`と`0x43`に書く。4 beatを数え終わってから、SLVERRを返す。

## なぜbeat数で数えるのか

`wlast`があるなら、それを見て終わればよさそうに見える。最終RTLをそのように変えて、間違ったburstの直後に、正しいburstを流してみた。

| burst | 送ったデータ | `wlast` |
|---|---|---|
| 1件目：`0x100`から4 beat | `A0, A1, A2, A3` | 0, **1**, 0, 1 |
| 2件目：`0x200`から2 beat | `B0, B1` | 0, 1 |

2件目のburstが書いた値は、次のようになった。

| 終わりの決め方 | word `0x80` | word `0x81` | 2件目の応答 |
|---|---|---|---|
| beat数（最終RTL） | `B0` | `B1` | OKAY |
| `wlast` | **`A2`** | **`A3`** | **OKAY** |

`wlast`で終わると、1件目は2 beatで終わり、`A2`と`A3`がバスに残る。slaveはこれを2件目のデータとして受け取る。間違えたのは1件目なのに、正しい2件目のデータが化け、しかもOKAYが返る。

AXI4のWチャネルにはIDがなく、どのburstのデータかは**順番と個数**だけで決まる。個数がずれると、その後のburstがすべてずれる。

対応していないburstでも、Wを全部受け取る理由は同じである。WRAPのburstに対して、Wを受け取らずにすぐSLVERRを返すようにすると、やはり次の正しいburstに前のデータが書かれた。

## エラーのregisterを2つに分ける

2種類のエラーは、どちらもSLVERRになる。そこで、`wlast`の間違いも`r_illegal`に入れてしまいたくなる。

しかし、`r_illegal`は書き込みも止める。上の1件目のburstで試すと、書かれたのは`A0`と`A1`だけで、`A2`と`A3`は消えた。応答はどちらもSLVERRなので、memoryの中身まで見ないと違いが分からない。

最終RTLでは、書き込みを止める`r_illegal`と、応答だけを変える`r_wlast_err`に分けた。

```systemverilog
assign s_bresp = r_illegal | r_wlast_err ? 2'b10 : 2'b00;
```

## 間違えたところ

- **違うチャネルのhandshakeを見た**：Wを待つ状態で`s_awvalid & s_awready`を見ていた。この状態では`awready=0`なので、いつまでも進まない。
- **beat数を`awburst`と比べた**：正しくは`awlen`である。INCRは`1`なので、もし進んでいれば、どのburstも2 beatで終わるところだった。
- **カウンタが2 bitしかなかった**：`awlen`は8 bitなので、5 beat以上のburstは終わらない。最終RTLをこの幅に戻して、6 beatの次に2 beatのburstを流すと、2件目のデータまで1件目の続きとして`0x46`と`0x47`に書き、応答は返らなかった。4 beatまでの確認では見つからない。
- **`awsize`を`3'b100`とした**：これは16 byteを表す。正しいburstがすべてエラーになる。
- **エラーを戻すところで1を入れた**：`IDLE`で`r_wlast_err`を0に戻すはずが、1にしていた。書き込みは正しいのに、応答だけが必ずSLVERRになった。

## 考察

**narrow burst**：`awsize`が4 byteより小さい転送は、規則違反ではない。1 byteで4 beatなら、連続する4 byteに書く。どのbeatも同じwordの中で、使うbyteの位置だけがずれていく。今回の回路でエラーの検査だけを外すと、4 beatが`0x40`から`0x43`の別々のwordに散らばった。対応するには、addressをbyte単位で持ち、beatごとに`2^awsize`を足せばよい。

**WRAP**：決まった範囲の端まで来たら、先頭へ折り返す。addressの上位は固定し、下位だけを進める形になる。

**複数のburstを同時に受け付ける場合**：Wを待っている間に次のAWを受けるなら、AWの情報をFIFOに並べておく。AXI4ではWはAWと同じ順に届くので、先頭から順に使えばよい。応答は、IDが違えば順番を入れ替えてもよいが、同じIDなら受け付けた順に返さなければならない。

## 最終RTLについて

RTLは[problems/day62/solution.sv](../problems/day62/solution.sv)、testbenchは[problems/day62/tb.sv](../problems/day62/tb.sv)に置いてある。

## まとめ

burstを受けるslaveでは、間違ったburstでも、約束した個数のデータを必ず受け取る。そうしないと、間違いが次の正しいburstに移る。

**Verilatorのlint（`--lint-only -Wall`）はエラーなしで通した。Issueの仕様をもとに別に作成したself-checking testbenchを、`ID_W=1, 4, 6`でそれぞれ8 seed実行し、すべて通った。** 1 beatと256 beat、対応していない`awburst`と`awsize`、`wlast`の間違い、AWより先に来るW、`wvalid`の途切れ、`bready`の遅れ、burst途中のresetを、cycleモデルおよびmemoryの参照モデルと比べて確認した。
