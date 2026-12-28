# 半導体フロントエンド設計100本ノック (60) Age Matrix Oldest-first Select

半導体フロントエンド設計100本ノック、第60問。

Issue Queueで待っている命令の中から、実行できるものを1つ選ぶ。[Day30](day30-priority-wakeup-selector.md)では、番号の一番小さいentryを選んだ。しかし、空いた場所へ次々に命令を入れていくと、entryの番号と命令の古さは関係がなくなる。

今回は、「どちらが古いか」を全部の組み合わせについて1 bitずつ覚えておき、**一番古い命令**を選ぶ。この表をage matrixと呼ぶ。

課題の詳細は[Day60 Issue](https://github.com/msyksphinz-self/semiconductor-frontend-100knocks/issues/60)。

## 今回の問題

### 仕様

- `age[i][j]=1`は、「iはjより古い」を表す。
- **allocate**：`alloc_idx`のentryを有効にし、有効なentryの中で一番新しいものとして登録する。
- **free**：`free_idx`のentryを無効にする。
- 同じcycleに同じ番号のfreeとallocateが来たら、古い命令を出して新しい命令を入れる動作になる。
- **select**：`req`が1で、しかも有効なentryを候補とする。その中で一番古い1つを、組合せ回路で選ぶ。候補がなければ`grant=0`、`grant_idx=0`。
- allocateとfreeの結果は、次のcycleから選択に反映される。
- 選択は、「自分より古い候補がいない」ことのANDで作る。priority encoderや年齢カウンタは使わない。
- resetはactive-lowの非同期resetで、全entryを無効にする。

```systemverilog
module age_matrix #(
  parameter int unsigned N = 8
) (
  input  logic                  clk,
  input  logic                  rst_n,
  input  logic                  alloc_valid,
  input  logic [$clog2(N)-1: 0] alloc_idx,
  input  logic                  free_valid,
  input  logic [$clog2(N)-1: 0] free_idx,
  input  logic [N-1: 0]         req,
  output logic [N-1: 0]         valid,
  output logic [N-1: 0]         grant,
  output logic                  grant_valid,
  output logic [$clog2(N)-1: 0] grant_idx
);
```

## 登録：行を0に、列を1に

新しく入ったentryは、誰よりも新しい。行列で書くと、次の2つになる。

- 自分の**行**を0にする：自分は誰よりも古くない。
- 自分の**列**を1にする：全員が自分より古い。

```systemverilog
if (alloc_valid) begin
  r_valid [alloc_idx] <= 1'b1;
  for (int i = 0; i < N; i++) begin
    r_age[alloc_idx][i] <= 1'b0;
  end
  for (int j = 0; j < N; j++) begin
    r_age[j][alloc_idx] <= 1'b1;
  end
end
```

freeのときは、valid bitを0にするだけで、行列には触らない。無効なentryは候補にならないので、古い値が残っていても使われない。次に同じ番号へ登録するときには、行と列がまとめて上書きされる。残りのentryどうしの順序は、もともと別のbitに入っているので、間が抜けても崩れない。

## 選択：見るのは列

自分より古いのは誰か。それが書いてあるのは、自分の行ではなく**列**である。`age[j][i]`を、jを動かしながら見ればよい。

```systemverilog
assign w_cand = req & r_valid;

always_comb begin
  for (int i = 0; i < N; i++) begin
    grant[i] = w_cand[i];
    for (int j = 0; j < N; j++) begin
      if ((j != i) & w_cand[j] & r_age[j][i]) begin
        grant[i] = 1'b0;
      end
    end
  end
end
```

まず自分が候補なら1にしておき、自分より古い候補が1つでもいたら取り消す。`for`で書いてあるが、展開すると、entryごとのANDになる。

2、0、3の順に登録したあとの行列が、次の図である。灰色のマスは、候補ではないentryに関係するbitと対角で、選択には使わない。オレンジのマスは、その列のentryより古い候補がいることを示す。

![2、0、3の順に登録した後のage matrix](figures/day60-age-matrix.png)

- **左、`req=1101`**：3つとも候補になる。候補の列のうち、オレンジのマスがないのは2の列だけなので、一番古い2が選ばれる。
- **右、`req=1001`**：2は要求していないので、候補から外れる。残った0と3のうち、古い方の0が選ばれる。

`grant`はもう答えなので、`grant_idx`はそれを番号に変えるだけ、`grant_valid`はORを取るだけでよい。

## 間違えたところ

最初の版は、選択を次の1行で書いていた。

```systemverilog
// 最初の版
assign grant[j] = req[j] & (r_age[j] == 'h0);
```

短いが、valid bitを見ていないことのほかに、考え方の間違いが3つ入っている。その3つを1つずつ、最終RTLに入れて動かしてみた。どれも`2, 0, 3`の順に登録した状態で、正解は`req=1101`なら2、`req=1001`なら0である。

| 間違い | `req=1101` | `req=1001` |
|---|---|---|
| 列ではなく行を見る | 3 | 3 |
| 候補以外の有効なentryとも比べる | 2 | **なし** |
| 対角を除かない | **なし** | **なし** |

**行を見る**：行が全部0なら「自分は誰よりも古くない」、つまり一番**新しい**という意味になる。oldest-firstのつもりが、ちょうど逆のnewest-firstになる。どちらもone-hotで1つを選ぶので、波形を眺めただけでは気づきにくい。

**候補以外とも比べる**：右の図で、2は一番古いが、要求していない。その2と比べてしまうと、0も3も「自分より古いのがいる」と判断して譲る。実行できる命令が2つもあるのに、何も選ばれない。古い命令がoperandを待っている間、Issue Queue全体が止まることになる。

**対角を除かない**：登録のとき、行を0にした後で列を1にするので、対角の`age[i][i]`は1になる。文字どおり読めば「自分は自分より古い」である。これを除かないと、全員が自分自身に譲ってしまう。

最初の版は、行を見て、しかも対角を除いていなかった。そのため、登録したentryは1つも選ばれず、valid bitも見ていなかったので、reset直後の空のentryが全部選ばれていた。

対角は、登録の代入の順番を入れ替えて、列を1にした後で行を0にすれば、0になる。そうすれば`j != i`の条件はいらない。こちらの書き方も、`N=8`でtestbenchに通ることを確かめた。

## 考察

**必要なbit数**：対角は使わない。残りも、iがjより古ければ、jはiより古くないので、`age[j][i]`は`age[i][j]`の反対になる。片側だけ持てば足りるので、`N(N-1)/2` bitで済む。`N=8`なら、64 bitが28 bitになる。

**ほかの方式との比較**：年齢をカウンタで持つと、選ぶときに多bitの比較を何段も重ねることになり、カウンタの周回も気にしないといけない。entryを詰め直して番号の順を古さの順に保つ方式なら、選択はDay30と同じpriority encoderで済む。その代わり、命令が抜けるたびに後ろのentryを全部動かすので、配線と電力がかかる。age matrixは、entryを動かさず、比較もANDだけで済む。

**`N`を増やしたとき**：1つのentryの判定は`N-1`個の条件のANDなので、論理の段数は`log N`でしか増えない。一方、行列のbit数は`N`の2乗で増え、`req`の1 bitは全部の列に配られる。大きくなると、先に面積と配線が苦しくなる。

**2つ同時に選ぶ場合**：1つ目を選んだ後、それを候補から外して同じ回路をもう一度通せば、2番目に古いものが選べる。ただし、直列につながるので遅くなる。「自分より古い候補がちょうど1つ」のentryを直接求めれば、並列に作れる。

## 最終RTLについて

RTLは[problems/day60/solution.sv](../problems/day60/solution.sv)、testbenchは[problems/day60/tb.sv](../problems/day60/tb.sv)に置いてある。

## まとめ

age matrixでは、行が「自分は誰より古いか」、列が「自分より古いのは誰か」を表す。登録では両方を書き、選択では列を見る。比べる相手は、いま要求している有効なentryだけに絞る。

**Verilatorのlint（`--lint-only -Wall`）はエラーなしで通した。Issueの仕様をもとに別に作成したself-checking testbenchを、`N=2, 4, 5, 8, 16`でそれぞれ8 seed実行し、すべて通った。** Issueの表、任意の順での登録と解放、同じ番号と別の番号の同時free + allocate、無効なentryへの`req`、ランダムな操作列を、順序付きリストの参照モデルと比べて確認した。
