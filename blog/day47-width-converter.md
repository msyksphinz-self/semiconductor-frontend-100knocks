# 半導体フロントエンド設計100本ノック (47) Ready/Valid Width Converter (32→8, 8→32)

半導体フロントエンド設計100本ノック、第47問。

今回はready/validのバス幅変換を設計してみた。32 bitのwordを8 bitずつに分けるダウンサイザと、8 bitを4つ集めて32 bitにするアップサイザの2つである。

どちらもshift registerで素直に作れた。つまずいたのは、「最後のbyteが出ていくcycle」と「次のデータを受け取るcycle」が重なる場合の扱いと、little-endianの並び順だった。

課題の詳細は[Day47 Issue](https://github.com/msyksphinz-self/semiconductor-frontend-100knocks/issues/47)。

## 今回の問題

バス幅の違うブロックをつなぐには、1つのtransactionを複数のbeatへ分割するか、複数のbeatを1つへ組み立てる必要がある。途中でどちらかが止まっても、データの欠落、重複、順序の入れ替わりを起こさないことが主題である。

### 共通仕様

- byte順はlittle-endian。32 bitの`[7:0]`が最初のbyteである。
- 部分ワードは扱わない。必ず4 byteで1 wordとする。
- 受理は`valid && ready`。`m_valid=1`の間、`m_data`は保持する。
- resetはactive-lowの非同期reset。resetで内部のデータはすべて無効になる。

### `rv_downsizer`（32→8）

- 1 wordを受理すると、次のcycleから4 byteを順に出す。
- `s_ready`は、保持しているbyteがないとき、または**最後のbyteがこのcycleに受理される**ときに1。
- 下流が毎cycle受け取り、上流が毎cycle送るなら、1 byte/cycleで途切れない。

### `rv_upsizer`（8→32）

- 4 byteそろうと、次のcycleから`m_valid=1`で1 wordを出す。
- `s_ready`は、組み立て済みのwordがないとき、または**そのwordがこのcycleに受理される**ときに1。
- 上流が毎cycle送り、下流が毎cycle受け取るなら、4 cycleごとに1 wordが途切れず出る。

```systemverilog
module rv_downsizer (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        s_valid,
    output logic        s_ready,
    input  logic [31:0] s_data,
    output logic        m_valid,
    input  logic        m_ready,
    output logic [7:0]  m_data
);

module rv_upsizer (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        s_valid,
    output logic        s_ready,
    input  logic [7:0]  s_data,
    output logic        m_valid,
    input  logic        m_ready,
    output logic [31:0] m_data
);
```

`s_`は受け取る側、`m_`は渡す側である。2つのmoduleが同じready/validの規則を守っていれば、片方の`m_`をもう片方の`s_`にそのままつなげられる。

## ダウンサイザ

残りbyte数を数えるカウンタと、受理したwordを持つレジスタで作った。レジスタは毎回右へずらし、常に下位8 bitを出す。こうすると、何byte目かを表すindexが要らない。

```systemverilog
assign s_ready = (r_remain_cnt == 'h0) || ((r_remain_cnt == 'h1) && m_ready);
assign m_valid = r_remain_cnt != 'h0;
assign m_data  = r_data[7: 0];

always_ff @ (posedge clk, negedge rst_n) begin
  if (!rst_n) begin
    r_remain_cnt <= 'h0;
    r_data       <= 'h0;
  end else begin
    if (s_valid & s_ready) begin
      r_remain_cnt <= 4;
      r_data       <= s_data;
    end else if (m_valid & m_ready) begin
      r_remain_cnt <= r_remain_cnt - 'h1;
      r_data       <= {8'h0, r_data[31: 8]};
    end
  end
end
```

残りbyte数がそのまま状態の役目をしている。0なら空、4〜1なら何byte目を出しているか。カウンタを減らすのは`m_valid && m_ready`のcycleだけなので、下流が止まっている間は残り数も`m_data`も変わらない。

ポイントは更新の優先順位である。残りが1で`m_ready=1`のcycleは、最後のbyteが出ていくと同時に`s_ready=1`になり、次のwordを受理する。このedgeでは「1減らす」と「4にする」が同時に起きるが、新しいwordの受理を優先して4にする。

## アップサイザ

受け取ったbyte数を数えるカウンタ（0〜4）と、組み立てるレジスタで作った。カウンタが4のときが組み立て済みである。

```systemverilog
always_ff @ (posedge clk, negedge rst_n) begin
  if (!rst_n) begin
    r_slv_cnt <= 3'h0;
  end else begin
    if (m_valid & m_ready) begin
      r_slv_cnt <= s_valid & s_ready ? 'h1 : 'h0;
      r_data    <= s_valid & s_ready ? {s_data[7: 0], 24'h0} : 'h0;
    end else if (s_valid & s_ready) begin
      r_slv_cnt <= r_slv_cnt + 'h1;
      r_data    <= {s_data, r_data[31: 8]};
    end
  end
end

assign m_valid = r_slv_cnt == 4;
assign m_data  = r_data;
assign s_ready = (r_slv_cnt != 4) || ((r_slv_cnt == 4) && m_ready);
```

新しいbyteを最上位に入れて右へずらす。4回ずらすと、最初のbyteが`[7:0]`、4つ目が`[31:24]`に来る。

| 受理 | `r_data` |
|---|---|
| 1つ目 `11` | `11 xx xx xx` |
| 2つ目 `22` | `22 11 xx xx` |
| 3つ目 `33` | `33 22 11 xx` |
| 4つ目 `44` | `44 33 22 11` = `32'h44332211` |

こちらも、wordが出ていくcycleに次のwordの1 byte目を受理することがある。そのときはカウンタを1にして、受理したbyteを`[31:24]`に置く。

組み立て中は`r_data`がそのまま`m_data`に見えているが、`m_valid=0`の間の`m_data`はdon't careなので問題ない。

## 波形で追ってみる

上のRTLをシミュレーションした。左はダウンサイザ単体で、Issueの期待動作の表と同じ入力に、下流の2 cycleのstallを加えたもの。右はダウンサイザとアップサイザを直結し（32→8→32）、最後の下流を4 cycle止めたものである。

![width converterの波形](figures/day47-width-converter-wave.png)

**左（ダウンサイザ）**：cycle 0〜5はIssueの表と一致する。cycle 4では最後のbyte `44`が出ていくので`s_ready=1`になり、同じcycleに次のword `88776655`を受理している。cycle 5から途切れずに`55`が出る。cycle 6〜7は下流が止まっていて（赤い帯）、`m_data=66`が保持される。

**右（直結）**：stallがない間は、8 bitの中間のバスに1 byte/cycleで流れ、cycle 5で最初のword `44332211`が出る。cycle 5〜8で最後の下流が止まると、次のことが同じcycleに起きる。

1. アップサイザは組み立て済みのwordを出せないので、`s_ready`（図の`8bit ready`）が0になる。
2. ダウンサイザは`m_ready=0`なので、`55`を保持する。
3. ダウンサイザの残りが1でないので、上流の`s_ready`も0になる。

下流の`m_ready`が、同じcycleのうちに組合せで上流の`s_ready`まで伝わっている。cycle 9で下流が再開すると、同じく1 cycleで全体が動き出す。

## 間違えたところ

**ダウンサイザの`s_ready`**：最初は残りが0のときだけ`s_ready=1`にしていた。最後のbyteが出ていくcycleに次のwordを受理できず、wordとwordの間に1 cycleの空きができて、1 byte/cycleで流れなかった。更新も「残りがあれば出力側だけ、空なら受理だけ」に分かれていたので、受理を優先する形に直した。

**アップサイザの並び順**：左へずらして新しいbyteを下に入れていた。最初のbyteが最後に`[31:24]`に来るので、big-endianの並びになる。一度は`{r_data[23:8], s_data}`と書いて24 bitになっていた。Day45のUART受信と同じく、右へずらして上に入れるのが正しい。

**wordの送出とbyteの受理が重なるcycle**：wordが出ていくcycleにカウンタを0に戻していて、同じcycleに受理したbyteが消えていた。三項演算子に余分な`:`を入れて、文法エラーにもなった。

## 規模を大きくしたときの考察

**`m_ready`から`s_ready`への組合せパス**：今回の仕様では、2つのmoduleとも`s_ready`が同じcycleの`m_ready`で決まる。これがあるので途切れずに流れるが、直結すると上の波形のとおり、最後の下流の`m_ready`から最初の上流の`s_ready`まで組合せでつながる。段数が増えるとこのパスが長くなる。切るには、間にskid buffer（2段のbuffer）を入れて、`s_ready`をFFから出す。その代わり、bufferの分だけ面積とlatencyが増える。

**shift registerとindex counter**：shift registerは、出す位置（または入れる位置）が常に同じなので、muxが要らない。代わりに毎回全bitを書き換える。index counterにすると、レジスタは受理のときだけ書けばよいが、ダウンサイザでは4:1のmux、アップサイザではbyteごとのenableが必要になる。消費電力を気にするならindex counter、回路を簡単にしたいならshift registerが向いている。

**一般のN:Mの幅変換**：MがNの整数倍なら、今回と同じ形でカウンタの上限がM/Nになるだけである。整数倍でない場合（例えば24→32）は、出力1 beatに入力の端数がまたがるので、両方の幅の最小公倍数の分だけ溜めるか、入力を一度byte単位にばらしてから組み立てる、といった工夫が必要になる。

**部分ワード**：最後のwordが4 byteに満たない場合を扱うには、どのbyteが有効かを示す`keep`（byte enable）と、packetの最後を示す`last`が必要になる。ダウンサイザは`keep`の立っているbyteだけを出し、アップサイザは`last`が来たら4 byteそろわなくても出す。

**big-endianのバス**：最初のbyteが`[31:24]`になるので、ダウンサイザは上位から出し（左へずらす）、アップサイザは下へ入れて左へずらす。今回の途中の版のアップサイザ（`{r_data[23:0], s_data}`）は、実はこの形になっていた。

## 最終RTLについて

RTLは[problems/day47/solution.sv](../problems/day47/solution.sv)、testbenchは[problems/day47/tb.sv](../problems/day47/tb.sv)に置いてある。

## まとめと今後の検証

ダウンサイザもアップサイザも、shift registerとカウンタ1本で作れる。大事なのは、出ていくcycleと受け取るcycleが重なる場合を正しく扱うことで、そのために`s_ready`が同じcycleの`m_ready`を見る。

**Verilatorのlint（`--lint-only -Wall`）はエラーなしで通した。Issueの仕様をもとに別に作成したself-checking testbenchを8 seedで実行し、すべて通った。** testbenchは、ダウンサイザとアップサイザそれぞれのcycle単位の参照モデルと、`s_ready`、`m_valid`、`m_data`を毎cycle比べる。Issueの2つの表、ランダムな`s_valid` / `m_ready`、長いstall中の保持、stallなしの1 byte/cycleと4 cycle/word、途中のresetを確認し、down→up（32→8→32）とup→down（8→32→8）の両方向の直結でも、データの順序、欠落、重複がないことを確かめた。
