# 半導体フロントエンド設計100本ノック (58) Physical Register Free List

半導体フロントエンド設計100本ノック、第58問。

Out-of-Order CPUのrenameで使う、「空いている物理レジスタの番号」を管理する回路を作る。中身はほとんどFIFOである。普通のFIFOと違うのは、分岐予測ミスのときに、配った番号を**一度にまとめて取り戻す**ことだ。

そのためにすることは、head pointerを昔の値に戻すだけである。

課題の詳細は[Day58 Issue](https://github.com/msyksphinz-self/semiconductor-frontend-100knocks/issues/58)。

## 今回の問題

| 操作 | いつ | 何をするか |
|---|---|---|
| 割り当て | rename時 | 先頭の番号を渡し、headを進める |
| 返却 | commit時 | 不要になった古い番号をtailに書き、tailを進める |
| 保存 | 分岐のrename時 | 外部が`head_ptr`の値を覚えておく |
| 復元 | 分岐予測ミス時 | headを`restore_ptr`に戻す |

- 物理レジスタは`NUM_PREG`本、論理レジスタは`NUM_AREG`本。循環バッファは`NUM_FREE = NUM_PREG - NUM_AREG` entryで、2のべき乗とする。
- reset後は、`NUM_AREG`から`NUM_PREG-1`までの番号が順に入っている。
- 復元のcycleは`alloc_valid=0`とし、割り当てない。同じcycleの返却は通常どおり処理する。
- 返却された番号は、次のcycleから使える。
- バッファがあふれないことと、`restore_ptr`が正しい範囲にあることは、入力側が守る。
- resetはactive-lowの非同期reset。

```systemverilog
module free_list #(
  parameter int unsigned NUM_PREG = 64,
  parameter int unsigned NUM_AREG = 32,
  localparam int unsigned NUM_FREE = NUM_PREG - NUM_AREG,
  localparam int unsigned PREG_W = $clog2(NUM_PREG),
  localparam int unsigned PTR_W = $clog2(NUM_FREE) + 1
) (
  input  logic              clk,
  input  logic              rst_n,
  // Allocate
  output logic              alloc_valid,
  input  logic              alloc_ready,
  output logic [PREG_W-1:0] alloc_preg,
  // Free at commit
  input  logic              free_valid,
  input  logic [PREG_W-1:0] free_preg,
  // Checkpoint / restore
  output logic [PTR_W-1:0]  head_ptr,
  input  logic              restore_valid,
  input  logic [PTR_W-1:0]  restore_ptr
);
```

`alloc_valid`がoutputなのは、番号を出す側がfree listだからである。`alloc_valid`は「空きあり」、`alloc_ready`は「1つください」と読むと分かりやすい。

## 配っても、番号は消えない

割り当てはheadを進めるだけで、バッファの中身は書き換えない。だからheadを戻せば、配った番号がそのまま空きに戻る。何本配っていても、1 cycleで済む。

```systemverilog
w_head_ptr_next = r_head_ptr;
if (restore_valid) begin
  w_head_ptr_next = restore_ptr;
end else if (w_alloc_fire) begin
  w_head_ptr_next = r_head_ptr + 'h1;
end

w_tail_ptr_next = r_tail_ptr;
if (free_valid) begin
  w_tail_ptr_next = r_tail_ptr + 'h1;
end
```

気になるのは、配った後の場所が、返却で上書きされないかである。

返却はcommitのときに起きる。1つの命令がcommitすると、その命令がもらった番号は確定し、もう取り戻すことはない。その代わりに、古い番号が1つ返ってくる。つまり、返却で使う場所は、いつも**確定した命令がもらった番号の場所**である。取り戻すかもしれない番号の場所には、届かない。

戻る先は、いつも同じ場所ではない。予測ミスした分岐がrenameされたときの位置であり、それより前の命令に配った番号は、使われたままにする。どこへ戻すかは外部が覚えているので、free listの中に保存用のレジスタはいらない。

## 1 bit多いpointer

headとtailがバッファの同じ場所を指すのは、2通りある。空きが1つもないときと、すべて空いているときである。

これを区別するために、pointerを1 bit広くして、何周目かを持たせる。`NUM_FREE=32`のとき、reset直後と32本配った後は次のようになる。

| 時点 | head | tail | 空き |
|---|---|---|---:|
| reset直後 | `0_00000` | `1_00000` | 32 |
| 32本配った後 | `1_00000` | `1_00000` | 0 |

reset直後のtailは0ではなく`NUM_FREE`、つまりちょうど1周先に置く。ここを0にすると「空きなし」の意味になってしまう。

空きの判定は、全bitを比べるだけでよい。バッファの位置には、周回のbitを除いた下位だけを使う。

```systemverilog
assign alloc_valid = (r_head_ptr != r_tail_ptr) & ~restore_valid;
assign alloc_preg  = r_freelist[r_head_ptr[PTR_W-2:0]];
```

## カウンタで数えると、復元でずれる

最初は、配った本数をカウンタで数えて、空きを判定していた。割り当てで1増やし、返却で1減らし、復元のときは計算し直す。

```systemverilog
// 途中の版
if (free_valid) begin
  w_alloc_cnt_next = w_alloc_cnt_next - 'h1;
end
if (restore_valid) begin
  w_alloc_cnt_next = restore_ptr + NUM_FREE - r_tail_ptr;
end
```

復元と返却が同じcycleに来ると、後の代入が前の`-1`を上書きする。しかも`r_tail_ptr`は、まだ返却を反映していない値である。その結果、返却された1本が数えられない。

`NUM_PREG=8`、`NUM_AREG=4`で、最終RTL（青）と、この計算を残した版（橙）に同じ入力を与えて比べた。

![復元と返却が同時に起きたときの波形](figures/day58-free-list-wave.png)

- **cycle 1**：分岐をrenameする。このときのhead、1を保存する。
- **cycle 3**：予測ミスで復元する。同時に、分岐より前の命令がcommitし、1番が返ってくる。
- **cycle 4**：headが1に戻り、5番から配り直す。空きは4つのはずだが、カウンタの版では3つになっている。
- **cycle 7**：最終RTLは、返却された1番を配る。カウンタの版は空きがないと判断して、配らない。

番号を二重に配るわけではない。次の復元で計算し直されるまで、使える番号が1つ少なく見えるだけなので、気づきにくい。

復元の式に返却の分を加えれば、カウンタのままでも直る。しかし、空きの数はheadとtailからいつでも分かる。**同じ情報を2か所に持つと、両方を正しく更新し続けなければならない。** 最終RTLではカウンタをなくした。

## 考察

**2のべき乗でないとき**：pointerに1を足すだけで一周できるのは、`NUM_FREE`が2のべき乗だからである。`NUM_FREE=6`で試すと、存在しない6番目と7番目の場所へ進んでしまい、返却された番号が失われた。対応するなら、最後の場所まで来たら位置を0に戻し、周回のbitを反転する。tailの初期値も「周回のbitが1、位置が0」に変える。この形にすると、`NUM_FREE`が6と12でも同じtestbenchに合格した。

**bitmap方式との比較**：物理レジスタごとに、空きかどうかを1 bitで持つ方法もある。返却は順番を気にせず、何本でも同時にできる。その代わり、空きを1つ探すのにpriority encoderがいる。復元するには、分岐ごとに、その後で割り当てた番号を記録しておく必要がある。循環バッファなら、保存するのはpointer 1つで済む。

**2-wideにすると**：1 cycleに2本配るなら、headとhead+1の2か所を読み、空きが1本だけのときの扱いを決める必要がある。1つのcycleの途中に分岐があれば、保存する値も「1本目を配った後のhead」になりうる。

## 最終RTLについて

RTLは[problems/day58/solution.sv](../problems/day58/solution.sv)、testbenchは[problems/day58/tb.sv](../problems/day58/tb.sv)に置いてある。

## まとめ

配った番号をバッファに残しておけば、headを戻すだけで、まとめて取り戻せる。空きの数は別に数えず、周回のbitを持つ2つのpointerから求める。

**Verilatorのlint（`--lint-only -Wall`）はエラーなしで通した。Issueの仕様をもとに別に作成したself-checking testbenchを、5種類の構成でそれぞれ8 seed実行し、すべて通った。** rename、commit、分岐予測ミスを模擬したモデルで、割り当ての順序、空になった後の再開、復元と返却の同時発生、復元のcycleに割り当てないこと、同じ番号が二重に配られないこと、番号が失われないことを確認した。
