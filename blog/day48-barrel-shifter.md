# 半導体フロントエンド設計100本ノック (48) Barrel Shifter

半導体フロントエンド設計100本ノック、第48問。

今回はbarrel shifterを設計してみた。任意の量のshiftを1 cycleの組合せ回路で行うもので、論理shift、算術shift、rotateを1つの回路で扱う。

`a >> shamt`と書けば1行で終わるが、今回はそれを禁止して、shift量の各bitに対応する段を並べて作る。左方向の段は持たず、入力と出力のbitの並びを反転して右方向の段を使い回す。

課題の詳細は[Day48 Issue](https://github.com/msyksphinz-self/semiconductor-frontend-100knocks/issues/48)。

## 今回の問題

- `WIDTH`は2のべき乗で`WIDTH >= 8`。デフォルトは`32`。
- clk、resetのない組合せ回路。
- `shamt`は`$clog2(WIDTH)` bit。

| `op` | 名前 | 動作 |
|---:|---|---|
| 000 | SLL | 論理左shift |
| 001 | SRL | 論理右shift |
| 010 | SRA | 算術右shift（MSBを埋める） |
| 011 | ROL | 左rotate |
| 100 | ROR | 右rotate |
| その他 | - | `y = a` |

実装には次の制約がある。

- `<<`、`>>`、`>>>`を、信号のshift量に対して使ってはならない。固定量のshiftは、配線またはgenerate内の定数で書く。
- `shamt[k]`で`2^k`だけ右へずらすmuxを`generate`で`$clog2(WIDTH)`段並べる。
- 左方向の演算は、入力をbit反転して右方向の段に通し、出力をbit反転して作る。
- 右へずらしたときに上から入るbitは、SRLとSLLは0、SRAは符号bit、rotateは下からあふれたbitとする。

```systemverilog
module barrel_shifter #(
    parameter int unsigned WIDTH = 32
) (
    input  logic [WIDTH-1:0]         a,
    input  logic [$clog2(WIDTH)-1:0] shamt,
    input  logic [2:0]               op,
    output logic [WIDTH-1:0]         y
);
```

## 構造

`WIDTH=8`なら段は3つで、それぞれ1、2、4だけ右へずらすか、そのまま通すかを`shamt`の各bitで選ぶ。

![barrel shifterの構造](figures/day48-barrel-shifter-structure.png)

最初に疑問に思ったのは、「段0で1ずらしたものが、段2の4ずらしにも掛かって、`shamt=5`（`101b`）で8ずれてしまわないか」ということだった。

実際には、ずれは掛け算ではなく足し算で重なる。各段は「受け取ったベクトルを、決まった量だけさらに右へずらす」配線とmuxでしかない。段2の出力のbit iは、段2の入力のbit i+4につながっているだけで、入力がすでに1ずれていても、つなぎ方は変わらない。1ずらしてから4ずらせば、合計で5である。足し算なので、段の順番を入れ替えても結果は同じになる。

## bitの動きで追ってみる

`a = 1001_0110`、`shamt = 5`（`101b`）のとき、各段でbitがどう動くかを4つのopで描いた。各マスの小さな文字は、そのbitが元の`a`のどのbitから来たかを表す。

![各段のbitの動き](figures/day48-barrel-shifter-bits.png)

- **SRL**：段0で1、段2で4ずれ、上には0（灰色）が入る。結果は`a >> 5`と同じ`0000_0100`になる。
- **SRA**：上に入るのは各段の入力のMSB（橙色）。段0で符号bitの`a7`が上に入るので、段2の入力のMSBもやはり`a7`である。どの段でも入力のMSBは元の符号bitのままなので、各段で自分の入力のMSBを複製すればよい。
- **ROR**：下からあふれたbit（緑色）が上に回る。段0では`a0`が上に回り、段2では下位4 bitの`a4`〜`a1`が上に回って、`1011_0100`になる。
- **SLL**：最初にbitの並びを反転すると、左shiftは右shiftになる。右の段を通してから、もう一度反転すれば`a << 5`の`1100_0000`になる。

## RTL

opを4つのフラグに分け、段の配列`w_a_tmp`を`generate`で順につないだ。

```systemverilog
assign w_is_left    = op == 3'b000 || op == 3'b011;
assign w_is_arith   = op == 3'b010;
assign w_is_logical = op == 3'b000 || op == 3'b001;
assign w_is_rotate  = op == 3'b011 || op == 3'b100;

logic [WIDTH-1: 0] w_a_tmp[$clog2(WIDTH)+1];
logic [WIDTH-1: 0] a_rev;
assign a_rev = {<<{a}};
assign w_a_tmp[0] = w_is_left ? a_rev : a; // If shift direction is left, reverse bit

generate for (genvar s = 0; s < $clog2(WIDTH); s++) begin: loop_STAGE
  localparam w = 1 << s;
  logic [w-1: 0] fill_bits;
  assign fill_bits = w_is_rotate  ? w_a_tmp[s][w-1: 0] :
                w_is_arith   ? {w{w_a_tmp[s][WIDTH-1]}} :
                'h0;
  assign w_a_tmp[s+1] = shamt[s] ? {fill_bits, w_a_tmp[s][WIDTH-1: w]} : w_a_tmp[s];
end endgenerate

logic [WIDTH-1: 0] w_a_last_rev;
assign w_a_last_rev = {<<{w_a_tmp[$clog2(WIDTH)]}};
assign y = !(w_is_left || w_is_logical || w_is_arith || w_is_rotate) ? a :
           w_is_left ? w_a_last_rev :
           w_a_tmp[$clog2(WIDTH)];
```

bitの反転にはストリーミング演算子`{<<{...}}`を使った。これはshiftではなく、bitの並びを逆にするものである。段のずらし量`1 << s`は定数なので、制約に反しない。

各段は`{fill_bits, w_a_tmp[s][WIDTH-1:w]}`で、上位に`w` bitの埋めるbitを置き、下位`w` bitを捨てる。埋めるbitは、rotateなら捨てる下位`w` bitそのもの、SRAなら入力のMSBを`w`個複製したもの、それ以外は0である。

未定義のop（101〜111）は、4つのフラグのどれにも当たらないので、最後のmuxで`a`をそのまま出す。

## 間違えたところ

**構文**：`parameter unsigned int`と書いていて（正しくは`int unsigned`）、ここから10個のエラーが連鎖した。ほかに`$clog`（正しくは`$clog2`）、ストリーミング演算子の中身の`{}`の抜け（`{<<x}`ではなく`{<<{x}}`）があった。最後のものは何度か見落とした。

**段0の入力が未接続**：反転した入力を作っていたが、段の配列の先頭`w_a_tmp[0]`につないでいなかった。

**埋めるbit**：最初は`w_a_tmp[WIDTH-1]`と書いていた。これは配列の`WIDTH-1`番目の要素（範囲外）で、符号bitではない。さらに、1 bitの値を`w` bitに代入していたので、上位が0になって符号bitが1つしか入らなかった。`{w{...}}`で複製する必要がある。rotateの場合も抜けていた。

**未定義のop**：最初は扱っていなかった。直した版では「SLL、SRL、rotateのどれでもない」を未定義としたため、SRAまで未定義扱いになり、SRAで`a`がそのまま出た。`w_is_arith`を加えて直した。

**lintの警告**：最初は段ごとに`always_comb`で`w_a_tmp[s+1]`に代入していて、Verilatorが`ALWCOMBORDER`と`UNOPTFLAT`を出した。`assign`に直すと`ALWCOMBORDER`は消えたが、`UNOPTFLAT`は残った。これは、Verilatorが配列`w_a_tmp`全体を1つの信号として扱い、「`w_a_tmp`を読んで`w_a_tmp`に書く」ことを組合せのループとみなすためである。実際には`[s]`を読んで`[s+1]`に書いているだけで、ループはない。消したい場合は、段の信号を`generate`のブロックの中で別々に宣言し、前の段を`loop_STAGE[s-1].xxx`で参照すればよい。

## 規模を大きくしたときの考察

**段数とmuxの本数、fan-out**：段数は`log2(WIDTH)`で、各段に2:1のmuxが`WIDTH`本ある。`WIDTH=32`なら5段で160本、64なら6段で384本である。`shamt[k]`は1本でその段の`WIDTH`本のmuxのselectを駆動するので、fan-outが大きく、buffer treeが必要になる。各段の出力bitは、次の段の「そのまま」と「ずらした先」の2本のmuxに入る。SRAでは、入力のMSBが埋めるbit `2^k`本にも入るので、最後の段ではfan-outが`WIDTH/2`を超える。

**左右を別々に持つか、反転で共有するか**：左右を別々に持つと、段のmuxが2倍（`WIDTH=32`で320本）になる。反転で共有すると、段は1組（160本）で済み、代わりに入力と出力の反転用に`WIDTH`本のmuxが2組（64本）増える。面積は共有のほうが小さいが、critical pathに2段のmuxが加わる。各段を3:1のmux（左、右、そのまま）にして、反転なしで両方向を扱う形もある。

**`shamt`のMSBを最初の段に置くか、最後の段に置くか**：結果は同じで、muxの本数も変わらない。違うのは配線とtimingである。`2^k`だけずらす段では、配線が`2^k` bit分の距離をまたぐので、MSBの段が最も長い配線を持つ。どこに置いても長い配線は1段分あるが、`shamt`のbitが届く時刻に差がある場合（例えば前段の加算器で計算したshift量の上位bitが遅れる場合）は、遅いbitの段を出力に近い後ろに置くと、そのbitから出力までの段数が減る。

**RV64の`SLLW`のような32 bit演算**：`SLLW`、`SRLW`、`SRAW`は下位32 bitだけを対象に、`shamt`は5 bitで、結果のbit 31を64 bitに符号拡張する。追加するのは次の3つである。

1. `shamt[5]`を0にする。
2. 右shiftでは、入力の上位32 bitを、`SRLW`なら0、`SRAW`なら`a[31]`で埋め、埋めるbitの元もbit 63ではなくbit 31にする。
3. 出力の下位32 bitを取り、bit 31で上位を符号拡張する。

32 bitのrotate（Zbbの`RORW`など）では、あふれたbitがbit 31の位置に回る必要があるので、入力を`{a[31:0], a[31:0]}`のように2回並べて右へずらし、下位32 bitを取る方法が簡単である。

## 最終RTLについて

RTLは[problems/day48/solution.sv](../problems/day48/solution.sv)、testbenchは[problems/day48/tb.sv](../problems/day48/tb.sv)に置いてある。

## まとめと今後の検証

barrel shifterは、`shamt`の各bitに対応する`log2(WIDTH)`段の「ずらすか通すか」のmuxでできる。ずれは足し算で重なるので、段の順番によらず合計のshift量になる。左方向はbit反転で右方向に変えられ、opごとの違いは「上から入るbit」の選び方だけになる。

**Verilatorのlint（`--lint-only -Wall`）は`WIDTH=8, 16, 32, 64`でエラーなしで通した。残った警告は`DECLFILENAME`（ファイル名とモジュール名の違い）と、上で説明した`UNOPTFLAT`である。Issueの仕様をもとに別に作成したself-checking testbenchを実行し、すべて通った。** `WIDTH=8`では、Issueの表と、`a`、`shamt`、`op`の全組合せ（未定義のopを含む）を参照モデルと比べた。`WIDTH=16, 32, 64`では、境界値（全0、全1、MSBのみ、LSBのみ、`1010…`、`0101…`、`0111…`と、`shamt`の0、1、`WIDTH-1`、各段を単独で使う値、`shamt`の全値）と、約20万回のランダムな入力を、それぞれ3 seedで確かめた。
