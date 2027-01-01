# 半導体フロントエンド設計100本ノック (63) Packet FIFO (with drop)

半導体フロントエンド設計100本ノック、第63問。

通信では、データをpacketというまとまりで受け取る。最後まで受け取ってから、CRCが合わずに丸ごと捨てることもある。そこで、**捨てるかどうかが決まるまで、読み出し側にデータを見せない**FIFOを作る。

普通のFIFOとの違いは、書き込みpointerが1本増えることだけである。

課題の詳細は[Day63 Issue](https://github.com/msyksphinz-self/semiconductor-frontend-100knocks/issues/63)。

## 今回の問題

`in_valid && in_ready`で1 wordを受け取る。そのときの動作は、次の3通りである。

| `in_last` | `in_drop` | 動作 |
|---|---|---|
| 0 | 無視 | 仮に書いておく |
| 1 | 0 | このwordも含めて、packet全体を確定する |
| 1 | 1 | このwordも含めて、packet全体を捨てる |

- 確定したpacketは、次のcycleから読み出せる。確定前のwordは見えない。
- `in_ready`は、仮のwordも含めた格納数が`DEPTH`未満のとき1。`out_ready`、`in_last`、`in_drop`には依存させない。
- 捨てたpacketの領域は、次のcycleから使える。
- `out_last`は、packetの最後のwordで1。
- packetの長さは1〜`DEPTH` wordで、これを超えないことは入力側が守る。
- `DEPTH`は2のべき乗。resetはactive-lowの非同期reset。

```systemverilog
module packet_fifo #(
  parameter int unsigned WIDTH = 8,
  parameter int unsigned DEPTH = 16
) (
  input  logic              clk,
  input  logic              rst_n,
  input  logic              in_valid,
  output logic              in_ready,
  input  logic [WIDTH-1: 0] in_data,
  input  logic              in_last,
  input  logic              in_drop,
  output logic              out_valid,
  input  logic              out_ready,
  output logic [WIDTH-1: 0] out_data,
  output logic              out_last
);
```

## 書き込みpointerを「仮」と「確定」に分ける

仮のpointer`r_tail`は、wordを受け取るたびに進む。確定のpointer`r_fixed_tail`は、packetを確定したときだけ動く。

```systemverilog
if (in_valid & in_ready) begin
  r_tail             <= r_tail + 'h1;
  r_mem[w_tail_idx]  <= in_data;
  r_last[w_tail_idx] <= in_last;
  if (in_last) begin
    if (in_drop) begin
      r_tail       <= r_fixed_tail;
    end else begin
      r_fixed_tail <= r_tail + 'h1;
    end
  end
end
```

捨てるときは、仮のpointerを確定の位置へ戻す。書いたデータは消さない。次のpacketが、同じ場所に上書きする。

[Day58](day58-free-list.md)のfree listでは、読み出し側のpointerを戻して、配った番号を取り戻した。今回は、同じことを書き込み側で行う。

確定のときに入れるのは、`r_tail`ではなく`r_tail + 1`である。`r_tail`は、いま受け取っている最後のwordを**書く位置**なので、そのまま入れると、最後のwordだけが確定から漏れる。

![確定と破棄が続く波形](figures/day63-packet-fifo-wave.png)

- **cycle 1**：Bが最後のwordで、AとBを確定する。次のcycleから`out_valid=1`になる。
- **cycle 2〜4**：C、D、Eを受け取る。仮のpointerは進むが、確定のpointerは2のままである。
- **cycle 4**：Eで破棄が決まる。次のcycleで、仮のpointerは2に戻る。同じcycleに、読み出し側はBを渡している。
- **cycle 5**：Fは、Cがあった場所に書かれる。読み出し側から見ると、Bの次はFである。

破棄と読み出しが同時に起きても、動くpointerが違うので、互いに影響しない。

## 空と満杯で、比べるpointerが違う

| 判定 | 比べるpointer | 理由 |
|---|---|---|
| 空（`out_valid`） | `r_head`と`r_fixed_tail` | 確定したwordだけを見せる |
| 満杯（`in_ready`） | `r_head`と`r_tail` | 仮のwordも場所を使っている |

空の判定に仮のpointerを使うと、捨てるはずのデータが見える。満杯の判定に確定のpointerを使うと、まだ読まれていないデータを上書きする。

pointerには、周回を表すbitを1つ加えてある。全bitが同じなら空、位置が同じで周回だけが違えば満杯である。

```systemverilog
assign w_full = (r_head[$clog2(DEPTH)] != r_tail[$clog2(DEPTH)]) &
                (w_head_idx == w_tail_idx);

assign out_valid = r_fixed_tail != r_head;
```

## 一周すると、packetの区切りがずれる

途中の版では、`r_last`を、確定するときに1にしていた。

```systemverilog
// 途中の版
r_fixed_tail       <= r_tail + 'h1;
r_last[w_tail_idx] <= 1'b1;
```

一見よさそうだが、**0に戻す文がない**。一度1になった場所は、resetするまで1のままである。

`DEPTH=4`で、長さ1、3、3のpacketを順に流すと、3つ目のpacketは次のように読み出された。

| 読み出したword | 正しい`out_last` | 途中の版の`out_last` |
|---|---:|---:|
| d（3つ目の先頭） | 0 | **1** |
| e | 0 | 0 |
| f（3つ目の最後） | 1 | 1 |

dが入った場所は、最初の長さ1のpacketが使った場所である。そのときの1が残っていたので、1つのpacketが「d」と「e、f」の2つに割れた。

データはすべて正しく、順番も合っている。バッファを一周するまで起きないので、短い確認では気づかない。

直し方は、データと同じように、毎回書くだけである。`r_last[w_tail_idx] <= in_last`とすれば、新しいwordが必ず古い値を消す。

## 合格しても、正しいとは限らない

最初の版では、周回のbitを含むpointerを、そのまま配列の添字に使っていた。

```systemverilog
// 途中の版（DEPTH=16なら、r_tailは5 bit）
r_mem[r_tail] <= in_data;
```

2周目に入ると、添字は16以上になる。ところが、ほかの間違いを直してからこの部分だけを残しても、testbenchには合格した。Verilatorが、余分な上位bitを無視して計算したためである。

SystemVerilogの規格では、配列の範囲の外に書いても何も起きず、読むと不定値になる。規格に従うシミュレータなら、2周目からデータが失われることになる。

これを教えてくれたのはlintだった。

```text
%Warning-WIDTHTRUNC: Bit extraction of array[15:0] requires 4 bit index, not 5 bits.
```

最終RTLでは、位置だけを取り出した`w_tail_idx`と`w_head_idx`を作り、添字にはこちらを使う。

## 考察

**約束より長いpacketが来たら**：`DEPTH=4`で、最後の印がないまま4 word書くと、`in_ready`も`out_valid`も0になり、そのまま止まった。満杯なので続きを受け取れず、確定していないので読み出しもできない。どちらの側も、相手が動くのを待っている。「満杯なのに、確定したwordが1つもない」という状態を見れば検出できる。その場合は、packetの残りを受け取りながら捨てればよい。

**読み出し側が別のclockなら**：渡すのは確定のpointerである。仮のpointerは、後で戻るかもしれない。ただし、[Day43](day43-async-fifo.md)のように、Gray codeにして2FFで受けるだけでは足りない。Gray codeで1 bitしか変わらないのは、pointerが1つずつ進むときだけで、確定のpointerは**packetの長さだけ一度に進む**からである。別のregisterで1つずつ追いかけてから渡すか、[Day42](day42-cdc-handshake.md)のhandshakeで値ごと渡す必要がある。

**packetの長さを先に知らせるには**：確定するときに、packetの長さを小さなFIFOへ書いておく。読み出し側は、先頭のwordより先に長さを読める。長さ1のpacketが並ぶこともあるので、全部を受けられるようにするなら、このFIFOにも`DEPTH`と同じ深さがいる。

## 最終RTLについて

RTLは[problems/day63/solution.sv](../problems/day63/solution.sv)、testbenchは[problems/day63/tb.sv](../problems/day63/tb.sv)に置いてある。

## まとめ

捨てるかもしれないデータは、仮のpointerで書いておき、決まってから見せる。空の判定には確定のpointer、満杯の判定には仮のpointerを使う。

**Verilatorのlint（`--lint-only -Wall`）はエラーなしで通した。Issueの仕様をもとに別に作成したself-checking testbenchを、4種類の構成でそれぞれ8 seed実行し、すべて通った。** Issueの表、長さ1から`DEPTH`までの確定と破棄、破棄と読み出しの同時発生、packet途中のreset、pointerの周回を含むランダムなpacket列を、参照キューと毎cycle比べて確認した。
