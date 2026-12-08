# 半導体フロントエンド設計100本ノック (50) Sequential Multiplier (shift-add)

半導体フロントエンド設計100本ノック、第50問。

今回はshift-addの逐次乗算器を設計してみた。32 bit × 32 bitの乗算を、1 cycleに1 bitずつ、32 cycleかけて計算する。RISC-Vの`MUL` / `MULH` / `MULHSU` / `MULHU`で必要になる、符号付きと符号なしの組み合わせも扱う。

最初は「被乗数を左へずらして64 bitの和に足していく」素直な形で作り、そのあと「積のレジスタを右へずらして、33 bitの加算器1つで済ませる」形に作り直した。符号付きの扱いでは、乗数の最上位bitの重みと、途中の値の符号をどう拡張するかでつまずいた。

課題の詳細は[Day50 Issue](https://github.com/msyksphinz-self/semiconductor-frontend-100knocks/issues/50)。

## 今回の問題

- 32 bit × 32 bit → 64 bit。
- `a_signed`、`b_signed`で、各オペランドを2の補数として扱うかを指定する。`a_signed=0, b_signed=1`も正しく計算する。

| 命令相当 | `a_signed` | `b_signed` |
|---|---:|---:|
| `MULHU` | 0 | 0 |
| `MULHSU` | 1 | 0 |
| `MULH` / `MUL` | 1 | 1 |

- `in_valid && in_ready`でオペランドを取り込む。`in_ready`はidleのときだけ1。
- 受理のcycleを0とし、cycle 1〜32で1 bitずつ処理する。1 cycleに加算は1回で、`*`は使わない。
- cycle 33に`out_valid=1`で`product`を出す。`out_ready`で受理されるまで保持し、受理の次のcycleにidleへ戻る。
- resetはactive-lowの非同期reset。

```systemverilog
module seq_multiplier (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        in_valid,
    output logic        in_ready,
    input  logic [31:0] a,
    input  logic [31:0] b,
    input  logic        a_signed,
    input  logic        b_signed,
    output logic        out_valid,
    input  logic        out_ready,
    output logic [63:0] product
);
```

## 符号付きの乗数をどう扱うか

符号なし×符号なしなら、筆算と同じで、`b`のbit iが1なら`a`を`2^i`倍したものを足していけばよい。`a`が符号付きなら、`a`を64 bitに符号拡張してから同じことをすればよい。

迷ったのは、`b`（乗数）が符号付きの場合だった。2の補数では、**最上位bitの重みだけがマイナス**である。

```
符号なし b = b31·(+2^31) + b30·2^30 + … + b1·2 + b0
符号付き b = b31·(−2^31) + b30·2^30 + … + b1·2 + b0
```

なので、bit 0〜30は符号に関係なく「足す」、bit 31だけは、`b`が符号付きなら`a`を`2^31`倍したものを「引く」。4 bitで`3 × (−2)`（`b = 1110`）を計算すると、`+6 +12 −24 = −6`になる。bit 3も足してしまうと`3 × 14`になる。

まとめると、`a_signed`は被乗数の拡張のしかただけに、`b_signed`は最後のcycleで足すか引くかだけに効く。2つは独立なので、`a_signed=0, b_signed=1`も同じ回路で扱える。

## 最初の形：被乗数を左へずらす

最初に作ったのは、`a`を64 bitに拡張したレジスタを毎cycle左へずらし、`b`のbit 0が1なら64 bitの`product`に足す形である。

```systemverilog
assign in_ready  = r_mul_cnt == 'h0;
assign out_valid = r_mul_cnt == 33;
...
end else if (r_mul_cnt != 'h0) begin
  r_mul_cnt <= r_mul_cnt + 'h1;
  if ((r_mul_cnt == 32) && r_b_signed) begin
    product <= r_ext_b[0] ? product - r_ext_a : product;
  end else begin
    product <= r_ext_b[0] ? product + r_ext_a : product;
    r_ext_a <= {r_ext_a[62: 0], 1'b0};
  end
  r_ext_b <= {1'b0, r_ext_b[31: 1]};
end
```

カウンタ`r_mul_cnt`を0（idle）、1〜32（処理中）、33（出力中）と数えると、`in_ready`と`out_valid`がそのまま比較で作れる。cycle tではbit t−1を処理し、cycle 32が最後の加算、cycle 33で結果を出す。

これで正しく動くが、加算器が64 bitになる。`a`のレジスタも64 bit要る。

## 33 bitの加算器にする

「上のbitから処理すれば加算器が32 bitで済むのでは」と考えたが、そうはならない。上から処理する（`acc = (acc << 1) + (b_i ? a : 0)`）と、`a`を足すのは常に`acc`の下位32 bitだが、その桁上がりが上位の端まで伝わることがあるので、64 bit分の桁上がりの経路が結局必要になる。

32 bitにできるのは、**下のbitから処理し、`a`ではなく積のほうを右へずらす**形である。

- 足す場所は、いつも積のレジスタの上位32 bit（`HI`）。
- 右へずらして下位に落ちたbitは、それ以降の加算で変わらない。足すのはいつもそれより上だからである。
- なので、加算器は`HI + a`の33 bit（キャリーを含む）で済む。33 bitの和`S`を、次のcycleの積の上位に置く。

```
次の P = { S[32:0], P[31:1] }      // 33 bit + 31 bit = 64 bit
```

![2つの方式の加算の推移](figures/day50-seq-multiplier-datapath.png)

図は4 bit版で`a = −3`（符号付き）× `b = 5`を計算したものである。左の方式では8 bitの加算器が要るが、右の方式では5 bitで済む。右の図では、`b`を積のレジスタの下位に入れておき、毎cycleの右シフトで使い終わったbitを押し出している（後述のFFの節約）。提出したRTLでは、`b`は別のレジスタに持っている。

### 途中の値の符号

この形で一番迷ったのは、`HI`を33 bitに拡張するときの最上位bitだった。答えは、`a`と同じく**`a_signed`で決める**。

```systemverilog
assign w_product_high[32   ] = r_a_signed ? product[63] : 1'b0;
assign w_product_high[31: 0] = product[63:32];
```

`a`が符号付きなら途中の値も負になりうるので、`HI[31]`で符号拡張する。`a`が符号なしなら、cycle 1〜31の途中の値は常に0以上である。このとき`HI[31]`が1になることがあるが、それは前のcycleの加算で出たキャリーが右シフトで入ってきたもので、符号ではない。例えば符号なしの`FFFF_FFFF × FFFF_FFFF`では、cycle 2の和が`0x1_7FFF_FFFE`になり、ずらした後の`HI`は`0xBFFF_FFFF`になる。これを符号拡張すると負の数として足してしまう。

最後のcycleで引くとき（`b_signed=1`）も、拡張の決め方は同じである。引いた結果の33 bitの和は符号付きの値になり、その最上位`S[32]`が右シフトで`product[63]`に入るので、積の符号も正しくなる。

### 33 bit版のRTL

```systemverilog
logic [32: 0] w_sum;
logic [32: 0] w_product_high;
assign w_product_high[32   ] = r_a_signed ? product[63] : 1'b0;
assign w_product_high[31: 0] = product[63:32];

always_comb begin
  w_sum = r_ext_b[0] ?
          (r_mul_cnt == 32 && r_b_signed) ? w_product_high - r_ext_a[32: 0] : w_product_high + r_ext_a[32: 0] :
          w_product_high;
  w_product_next = {w_sum[32: 0], product[31: 1]};
end
...
if (in_valid & in_ready) begin
  r_mul_cnt  <= 'h1;
  product    <= 'h0;
  r_ext_a    <= a_signed ? {a[31], a[31: 0]} : {1'b0, a[31: 0]};
  r_ext_b    <= b;
  r_a_signed <= a_signed;
  r_b_signed <= b_signed;
end else if (r_mul_cnt == 33) begin
  if (out_valid & out_ready) begin
    r_mul_cnt <= 'h0;
  end
end else if (r_mul_cnt != 'h0) begin
  product   <= w_product_next;
  r_ext_b   <= {1'b0, r_ext_b[31: 1]};
  r_mul_cnt <= r_mul_cnt + 'h1;
end
```

`a`は受理のときに33 bitへ拡張して保存しておく。足さないcycleも、`HI`を拡張したもの（`w_product_high`）をそのまま`S`にして右へずらす。

## 波形で追ってみる

33 bit版のRTLをシミュレーションした。`a = FFFF_FFFD`（−3、`a_signed=1`）× `b = 0000_0005`（`b_signed=0`）で、答えは`FFFF_FFFF_FFFF_FFF1`（−15）である。

![逐次乗算器の波形](figures/day50-seq-multiplier-wave.png)

- cycle 0で受理し、`in_ready`が0になる。受理の直後に`a`、`b`、`a_signed`、`b_signed`を別の値に変えているが、結果には影響しない。
- cycle 1〜32が処理中で、`r_mul_cnt`が1〜32と進む。`b`のbit 0が1なのでcycle 1で`a`を足し、cycle 2からは`product`の上位が`FFFF_FFFE`（−3を右へ1つずらしたもの）、下位の上端に和のbit 0が入った`8000_0000`になる。その後は足さないcycleでも、負の値の符号を保ったまま右へずれていく。
- cycle 33で`out_valid=1`になり、`product = FFFF_FFFF_FFFF_FFF1`が出る。cycle 33〜35は`out_ready=0`なので、そのまま保持する。cycle 36で受理され、cycle 37から`in_ready=1`に戻る。

## 間違えたところ

**64 bit版**

- moduleの`(`が抜けていた。
- 処理中にカウンタを増やしていなかったので、1のまま止まっていた。
- `b`を右へずらしていなかったので、毎cycle同じbit 0を見ていた。
- 左シフトを`{r_ext_a[63:1], 0}`と書いていた。これはbit 0を捨てて、下に幅の決まっていない`0`を付けている。正しくは`{r_ext_a[62:0], 1'b0}`。
- `b_signed`を取り込んでいなかった。受理のときに`product`を0に戻していなかった。`product`に何もつないでいなかった。
- `r_result <= r_result <= …`と、2つ目の`<=`が比較演算子になっていた。
- 最初は`r_mul_cnt == 32`のcycleに、最後の加算と`out_valid=1`が同時に起きていた。0、1〜32、33と数えて分けた。

**33 bit版**

- 最初は上位の和だけから次の値を作っていて、積の下位32 bitが毎cycle消えていた。
- `a_signed`を使わず、和を64 bitの文脈でゼロ拡張して作っていた。
- 次の値の下位に、自分自身（`w_product_next[31:1]`）を使って、組合せのループになっていた。
- 足さないcycleだけ、拡張していない`product[63:32]`を使っていた。`a`が負で`b`のbitが0のcycleに、上から0が入って符号が消えた（`−1 × 1`が`0x0000_0001_FFFF_FFFF`になった）。

**lint**：`a_signed=0`のときの`a`を`{1'b0, a}`のように幅をそろえて書き、`WIDTHEXPAND`を消した。

## 規模を大きくしたときの考察

**オペランドの符号の処理**：今回は符号拡張で直接計算した。`a`は拡張して足し、`b`は最上位bitだけ引く。もう1つの方式は、両方を絶対値にして符号なしで掛け、最後に積の符号を戻すもので、考え方は単純だが、オペランドの符号反転（32 bit）と積の符号反転（64 bit）の回路が別に要る。latencyを33に保つなら、それらを受理のcycleと出力のcycleに入れることになり、その分の加算器とdelayが増える。符号拡張の方式なら、最後のcycleで加算器に`~a`と+1を入れるだけで済む。

**`product`のレジスタに乗数を同居させる**：右へずらす方式では、積の下位32 bitは最初は空いていて、毎cycle上から1 bitずつ埋まっていく。一方、乗数`b`は毎cycle 1 bitずつ使い終わる。なので、受理のときに積の下位へ`b`を入れておけば、`b`のbitが1つずつbit 0に来て、使い終わった跡に積の下位が入っていく。FFは、64 bit版の160 bit（`a` 64 + `b` 32 + 積 64）、提出した33 bit版の129 bit（`a` 33 + `b` 32 + 積 64）に対して、97 bit（`a` 33 + 積 64）で済む。

**加算器の幅と桁上がり**：64 bit版では、64 bitの加算器（と64 bitの減算器）が必要で、桁上がりも64 bit分伝わる。33 bit版では、加算器は33 bit 1つで、33 bit目（符号なしならキャリー、符号付きなら符号）は右シフトで積の最上位に入る。キャリーを捨てずにレジスタへ入れるので、32 bitの加算でも情報は落ちない。拡張のbitを`a_signed ? HI[31] : 0`とするのは、符号なしのとき`HI[31]`がキャリーである場合があるからである。

**0を飛ばす早期終了**：残りの乗数のbitがすべて0になったら終わる、という早期終了を入れると、小さい`b`ほど早く終わる。平均latencyは`b`の値の分布で決まり、一様なランダムな32 bitの値ならほぼ32 cycleのままだが、小さい値が多い用途では大きく縮む。符号付きの負の`b`は上位がすべて1なので、そのままでは早く終わらない。一方で、latencyが`b`の大きさで変わるので、`b`が秘密の値（暗号の鍵など）の場合は、処理時間から値が漏れるtiming攻撃の原因になる。暗号の用途では、データによらずlatencyが一定であることが求められる。

**組合せの乗算器、Boothとの比較**：組合せの32×32乗算器は、32個の部分積をCSA（Wallace tree）で足し、最後に64 bitの加算器で1つにする。1 cycleで終わるが、AND 1024個と全加算器がおよそ千個規模で、面積が大きく、delayも段数分長い。shift-addの逐次乗算器は、33 bitの加算器1つとレジスタだけで済むが、33 cycleかかる。radix-4のBooth（Day68）では、乗数を2 bitずつ見て部分積を半分にできるので、逐次なら16 cycle程度、組合せならCSAの入力が半分になる。

## 最終RTLについて

33 bit版を[problems/day50/solution.sv](../problems/day50/solution.sv)、64 bit版を[problems/day50/solution_64bit_adder.sv](../problems/day50/solution_64bit_adder.sv)、testbenchを[problems/day50/tb.sv](../problems/day50/tb.sv)に置いてある。

## まとめと今後の検証

shift-addの乗算器は、乗数のbitを1つずつ見て足すだけだが、符号付きを扱うには、乗数の最上位bitの重みがマイナスであることと、途中の値をどう拡張するかを正しく扱う必要がある。積のほうを右へずらすと、加算器は33 bitで済み、乗数を積のレジスタの下位に同居させることもできる。

**Verilatorのlint（`--lint-only -Wall`）は、2つの版ともエラーなしで通した。残った警告は`DECLFILENAME`（ファイル名とモジュール名の違い）だけである。Issueの仕様をもとに別に作成したself-checking testbenchを、33 bit版は8 seed、64 bit版は3 seedで実行し、すべて通った。** testbenchは、cycle単位の参照モデルと`in_ready`、`out_valid`を毎cycle比べ、`out_valid=1`の間は`product`も比べる。Issueの表、境界値8個（0、1、2、−1、−2、最大、最小、最小+1）の全組と4通りの符号の組み合わせ、ランダムなオペランドとランダムな`in_valid` / `out_ready`（1 seedあたり約1,400件）、latencyがちょうど33 cycleであること、受理直後に`a`、`b`、`a_signed`、`b_signed`を変えても結果が変わらないこと、100 cycle以上の出力のstall中の保持と受理の停止、処理中と出力待ちの途中のresetを確認した。
