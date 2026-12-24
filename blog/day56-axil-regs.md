# 半導体フロントエンド設計100本ノック (56) AXI4-Lite Slave Register Block

半導体フロントエンド設計100本ノック、第56問。

CPUから読み書きされるレジスタを、AXI4-Liteのslaveとして作る。レジスタは4本だけである。難しいのはレジスタではなくバスの側で、書き込みのaddressとdataが**別のチャネルで、どちらが先に来るか分からない**。

課題の詳細は[Day56 Issue](https://github.com/msyksphinz-self/semiconductor-frontend-100knocks/issues/56)。

## 今回の問題

### レジスタマップ

| offset | 名前 | 動作 |
|---|---|---|
| `0x00` | CTRL | 読み書き可 |
| `0x04` | STATUS | 読み出し専用。書き込むとSLVERR |
| `0x08` | DATA | 読み書き可 |
| `0x0C` | IRQ | bit[7:0]。1を書いたbitが0になる（W1C） |
| `0x10`以上 | なし | SLVERR。読み出し値は0 |

### 仕様

- 書き込みaddress（AW）と書き込みdata（W）は、独立に受理する。どちらが先でも、同時でもよい。
- 両方がそろった次のcycleに、レジスタへ反映して`bvalid=1`にする。
- `bready`が来るまで`bresp`を保持し、その間は次のAWとWを受理しない。
- `wstrb[i]=1`のbyteだけを更新する。IRQのクリアは`wstrb[0]=1`のときだけ有効。
- 読み出しは、AR受理の次のcycleに`rvalid=1`。`rready`まで`rdata`と`rresp`を保持し、その間は次のARを受理しない。
- 読み出しと書き込みは独立に進む。
- IRQの同じbitで`irq_set`とW1Cが重なったら、`irq_set`を優先する。
- `irq`は、IRQの8 bitのOR。
- resetはactive-lowの非同期reset。

ポートは、AXI4-Liteの5チャネル（AW、W、B、AR、R）と、レジスタ側の`ctrl`、`status_in`、`irq_set`、`irq`である。

## 書き込み：遅い方を待つ

AWとWのうち、先に来た方は覚えておく必要がある。そこで、チャネルごとに「受理済み」のフラグと、値を保存するFFを持つ。

```systemverilog
assign w_aw_fire_next = w_b_fire ? 1'b0: r_aw_fire | w_aw_fire;
assign w_w_fire_next  = w_b_fire ? 1'b0: r_w_fire | w_w_fire;

assign w_wr_commit = (r_wr_state == WR_IDLE) &
                     w_aw_fire_next &
                     w_w_fire_next;
```

`w_aw_fire_next`は「もう受理したか、今このcycleで受理した」という意味になる。AWとWの両方でこれが1になったcycleが、書き込みの成立である。

ただし成立するcycleには、遅い方の値はまだFFに入っていない。先に来た方はFFから、今来た方は入力から取る。

```systemverilog
assign w_wr_addr_next = r_aw_fire ? r_wr_addr : s_awaddr;
assign w_wr_data_next = r_w_fire ? r_wr_data : s_wdata;
assign w_wr_strb_next = r_w_fire ? r_wr_strb : s_wstrb;
```

選択に使うのは`r_aw_fire`で、`w_aw_fire_next`ではない。最初はこれを取り違えていた。`w_aw_fire_next`は、AWが先に来ていた場合にも1になるので、保存した値と入力のどちらを使うべきかを区別できない。

## 読み出し：待ち合わせはない

読み出しで受け取るのはARだけなので、状態は「待っている」と「返している」の2つで足りる。ARを受理したcycleに、値を選んで`s_rdata`のFFに入れる。

```systemverilog
case (w_rd_addr_next[11:2])
  10'h000 : begin s_rdata <= r_ctrl         ; s_rresp <= 2'b00; end
  10'h001 : begin s_rdata <= status_in      ; s_rresp <= 2'b00; end
  10'h002 : begin s_rdata <= r_data         ; s_rresp <= 2'b00; end
  10'h003 : begin s_rdata <= {24'h0, r_irq} ; s_rresp <= 2'b00; end
  default : begin s_rdata <= 'h0            ; s_rresp <= 2'b10; end
endcase
```

（最終RTLでは、書き込み側と同じ形でARのaddressもFFに保存している。しかし、addressを使うのは受理したcycleだけなので、このFFはなくてもよい。`s_araddr`を直接使えば足りる。）

## 応答を待つ間に、割り込みが消えた

いちばん見つけにくかったのは、書き込みの成立を表す`w_wr_commit`の間違いである。途中の版には、状態の条件がなかった。

```systemverilog
// 途中の版
assign w_wr_commit = w_aw_fire_next & w_w_fire_next;
```

「受理済み」のフラグは、応答が受け取られるまで1のままである。そのため、`bready`を待っている間は`w_wr_commit`も1が続く。

CTRLとDATAなら、同じ値を何度も書き直すだけで害はない。ところがIRQはW1Cなので、待っている間ずっとクリアし続けることになる。

最終RTL（fixed）と、そこから状態の条件だけを外したもの（before fix）に、同じ入力を与えて比べた。`IRQ[0]`は、最初から1になっている。

![応答待ちの間に割り込みが消える波形](figures/day56-axil-irq-wave.png)

- **cycle 1**：AWに続いてWが届き、書き込みが成立する。次のcycleで`IRQ[0]`が0になる。
- **cycle 2**：`bready`を待っている間に、新しい割り込みが来る。`irq_set`が優先なので、どちらの版でも次のcycleで`IRQ[0]`が1になる。
- **cycle 3**：修正前は`commit`がまだ1なので、今立ったばかりの`IRQ[0]`を消してしまう。

ソフトウェアは1回しかクリアしていないのに、その後に来た割り込みまで消える。しかも、`bready`がすぐに返ってくれば起きない。

`r_wr_state == WR_IDLE`を条件に加えると、`w_wr_commit`は成立したcycleだけ1になる。**副作用のあるレジスタでは、「書き込みが1回」であることを1 cycleのパルスで表す**必要がある。

## 半分のseedで通ってしまったバグ

読み出し側の最初の版では、addressの選択に`r_ar_fire`を使っていたが、この信号に代入する文を書き忘れていた。

シミュレーションでは、代入のない信号の初期値をseedごとに乱数で決めていた。1になったseedでは、reset直後の読み出しから失敗する。0になったseedでは、いつも`s_araddr`が選ばれるので、正しく動いてしまう。6 seedのうち3 seedでは、この間違いによる失敗が1回も出なかった。

一方、lintは最初から指摘していた。

```text
%Warning-UNDRIVEN: Signal is not driven: 'r_ar_fire'
```

作りかけのRTLでは未使用や未駆動の警告がたくさん出るので、つい読み飛ばしてしまう。書き終えたら、`UNDRIVEN`が残っていないかを必ず確認したい。

## 考察

**AWとWを一緒に受理してはいけないのか**：AXIの規則では、slaveは`awvalid`と`wvalid`の両方を待ってから`awready`と`wready`を返してもよい。その作り方なら、フラグも保存用のFFもいらない。今回は、片方だけでも受理することがIssueの条件なので、FFを持つ形になった。

**待ってはいけない向き**：反対に、masterは`awready`や`wready`を待ってから`awvalid`や`wvalid`を出してはいけない。両側が相手を待つと、デッドロックになる。slaveの側では、`bready`を待ってから`bvalid`を出すことも禁止されている。

**複数outstandingへの対応**：このRTLは応答を返し終えるまで次を受理しないので、書き込みも読み出しも最短で2 cycleに1回になる。続けて受理するなら、AWとWをそれぞれFIFOで受け、応答もFIFOに積む形になる。

**レジスタが増えたとき**：読み出しのmuxは、レジスタの本数とともに大きくなる。間に合わなくなったら、muxの途中にFFを1段入れて、`rvalid`を1 cycle遅らせる。AXIのhandshakeなら、latencyが増えてもmasterは変更しなくてよい。

## 最終RTLについて

RTLは[problems/day56/solution.sv](../problems/day56/solution.sv)、testbenchは[problems/day56/tb.sv](../problems/day56/tb.sv)に置いてある。

## まとめ

AXI4-Liteの書き込みでは、先に来た方を覚えて、遅い方がそろったcycleで1回だけ書く。この「1回だけ」が崩れると、普通のレジスタでは気づかないまま、W1Cのレジスタで割り込みを取りこぼす。

**Verilatorのlint（`--lint-only -Wall`）はエラーなしで通した。Issueの仕様をもとに別に作成したself-checking testbenchを8 seed実行し、すべて通った。** AWとWの到着順、`wstrb`の全16通り、SLVERR、応答の保持、`irq_set`とW1Cの同時発生、読み書きの同時進行、全チャネルをランダムに動かしたときの動作、途中のresetを、cycle単位の参照モデルと比べて確認した。
