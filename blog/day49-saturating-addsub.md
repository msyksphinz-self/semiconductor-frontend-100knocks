# 半導体フロントエンド設計100本ノック (49) Saturating Adder / Subtractor

半導体フロントエンド設計100本ノック、第49問。

今回は飽和演算の加減算器を設計してみた。DSPやベクトル演算では、overflowしたときに値を一周（wrap）させず、表現できる最大値か最小値に張り付かせる。unsignedとsignedでは、overflowの条件も張り付く先も違う。

主題は、**1つの加算器から、4通り（unsigned / signed × 加算 / 減算）のoverflowをどう検出するか**である。値を広い幅で計算して範囲と比べれば簡単だが、今回はそれを禁止して、キャリーと符号bitだけで判定する。

課題の詳細は[Day49 Issue](https://github.com/msyksphinz-self/semiconductor-frontend-100knocks/issues/49)。

## 今回の問題

### 仕様

- `WIDTH >= 2`。デフォルトは8。clockもresetもない組合せ回路。
- `sub=0`なら`a + b`、`sub=1`なら`a - b`。
- `is_signed=1`なら、オペランドと結果を2の補数として扱う。
- 真の結果が範囲内ならそのまま出し、`sat=0`。範囲外なら次の値へ飽和し、`sat=1`。

| 型 | 範囲 | 上へ外れたとき | 下へ外れたとき |
|---|---|---|---|
| unsigned | `0 〜 2^W-1` | `2^W-1` | `0` |
| signed | `-2^(W-1) 〜 2^(W-1)-1` | `2^(W-1)-1` | `-2^(W-1)` |

### 実装の制約

- 加算器と減算器を別々に持たず、1つの`WIDTH+1` bit以下の加算器（`a + (b ^ sub) + sub`）を共有する。
- `WIDTH`を広げて範囲と比べるのではなく、キャリーと符号bitからoverflowを判定する。

Issueの決定事項で、算術の`+`はこの1か所だけ、`-`や値どうしの大小比較、`$signed`で符号拡張した演算は使わない、と決めている。

```systemverilog
module saturating_addsub #(
    parameter int unsigned WIDTH = 8
) (
    input  logic [WIDTH-1:0] a,
    input  logic [WIDTH-1:0] b,
    input  logic             sub,
    input  logic             is_signed,
    output logic [WIDTH-1:0] y,
    output logic             sat
);
```

### 期待動作（WIDTH=8）

| 型 | 演算 | 真の結果 | `y` | `sat` |
|---|---|---:|---:|---:|
| unsigned | 200 + 100 | 300 | 255 | 1 |
| unsigned | 5 - 10 | -5 | 0 | 1 |
| unsigned | 200 - 100 | 100 | 100 | 0 |
| signed | 100 + 100 | 200 | 127 | 1 |
| signed | -100 + -100 | -200 | -128 | 1 |
| signed | -128 - 1 | -129 | -128 | 1 |
| signed | 0 - (-128) | 128 | 127 | 1 |
| signed | 5 + (-3) | 2 | 2 | 0 |

## 減算を加算器で行う

2の補数では、`a - b = a + (~b) + 1`である。`sub`が1のとき、`b`の全bitを反転し、最下位に`sub`を足す。

```systemverilog
assign bx     = b ^ {WIDTH{sub}};
assign result = a + bx + sub;      // result は WIDTH+1 bit
```

`result`を`WIDTH+1` bitにしておくと、最上位の`result[WIDTH]`が加算器のキャリーになる。この1本の加算器で、4通りすべての演算を行う。

## overflowの判定

### unsigned：キャリーで分かる

加算では、和が`2^W`以上になると、`WIDTH` bitに収まらずキャリーが1になる。だから**加算はキャリー=1でoverflow**である。

減算はキャリーの意味が逆になる。`a + (~b) + 1`は`a - b + 2^W`と同じなので、`a >= b`ならキャリーが1、`a < b`（結果が負）ならキャリーが0になる。つまり**減算はキャリー=0でunderflow**である。減算のキャリーは「借りがなかった」ことを表していて、極性が加算と逆になる。

| 演算 | overflowの条件 | 張り付く先 |
|---|---|---|
| unsigned 加算 | キャリー = 1 | `2^W-1`（上） |
| unsigned 減算 | キャリー = 0 | `0`（下） |

unsignedの加算は上にしか外れず、減算は下にしか外れない。張り付く先は`sub`だけで決まる。

### signed：符号bitで分かる

signedのoverflowは、**同じ符号どうしを足したのに、結果の符号が変わった**ときに起きる。正と正を足して負になったら上へ、負と負を足して正になったら下へ外れている。符号の違う数を足したときは、結果は必ず2つの間に入るのでoverflowしない。

ここで「足した2つ」は`a`と`bx`（反転後）であることがポイントである。減算でも、加算器から見れば`a + bx + 1`を計算しているので、`a`と`bx`の符号bitを比べればよい。

| 条件 | 意味 | 張り付く先 |
|---|---|---|
| `a`と`bx`の符号が同じ、かつ和の符号が`a`と違う | signed overflow | `a`が正なら最大値、負なら最小値 |

張り付く先は`a`の符号で決まる。overflowが起きるのは`a`と`bx`の符号が同じときだけなので、`a`の符号がそのまま外れた方向になる。

## RTL

```systemverilog
always_comb begin
  if (!is_signed) begin
    if (sub & !result[WIDTH]) begin
      y   = 'h0;
      sat = 1'b1;
    end else if (!sub & result[WIDTH]) begin
      y   = UNSIGNED_MAX;
      sat = 1'b1;
    end else begin
      y   = result[WIDTH-1: 0];
      sat = 1'b0;
    end
  end else begin
    if (a[WIDTH-1] == bx[WIDTH-1] && result[WIDTH-1] != a[WIDTH-1]) begin
      if (!a[WIDTH-1]) begin
        y = SIGNED_MAX;
        sat = 1'b1;
      end else begin
        y = SIGNED_MIN;
        sat = 1'b1;
      end
    end else begin
      y = result[WIDTH-1: 0];
      sat = 1'b0;
    end
  end
end
```

上の2つの表を、そのまま場合分けにした形である。比較は`==` / `!=`の1 bitどうしだけで、値の大小比較はない。

## 結果を図にする

`WIDTH=4`で、`a`と`b`の全組み合わせを上のRTLでシミュレーションし、4通りの演算の結果を表にした。数字が`y`、赤い枠が`sat=1`（飽和した）マスである。

![飽和加減算の結果](figures/day49-saturating-map.png)

- **unsigned 加算**：右下の三角形（和が16以上）がすべて15に張り付いている。
- **unsigned 減算**：右上の三角形（`a < b`）がすべて0に張り付いている。
- **signed 加算**：左上（負＋負）が-8に、右下（正＋正）が7に張り付いている。正と負を足す部分（右上と左下）には赤い枠がない。
- **signed 減算**：右上（負−正）が-8に、左下（正−負）が7に張り付いている。

signed 減算の`a=0`、`b=-8`のマスに注目すると、`0 - (-8) = 8`は範囲外なので7に飽和している。8 bitでの`0 - (-128)`に当たるケースである。

## `0 - (-128)`がなぜ特別か

`-b`を先に計算して`a + (-b)`とする実装を考える。`b = -128`の符号を反転すると`+128`だが、これは8 bitのsignedでは表現できず、2の補数で計算すると`-128`のままになる。すると`0 + (-128)`になり、正と負ではなく負どうしの足し算に見える。結果は`-128`で、符号も変わらないので、overflowを見逃してしまう。

今回の実装は`a + ~b + 1`を1つの加算器でまとめて計算するので、`-b`という中間の値を作らない。`bx = ~(-128) = 127`は表現できるので、符号bitの比較が正しく働く。

## 間違えたところ

今回は、最初に提出した版がそのままtestbenchを通った。

細かい点として、最大値の定数を`(1 << WIDTH) - 1`と32 bitの`int`で計算していた。`WIDTH=32`では`1 << 32`が0になり、`0 - 1 = -1`（全bit 1）になるので、たまたま正しい値になる。`WIDTH`が33以上だとsignedの最大値が正しくなくなるので、`'1`や`{1'b0, {(WIDTH-1){1'b1}}}`と書く方が幅に依存しない。

## 規模を大きくしたときの考察

**クリティカルパス**：加算器のキャリーと最上位の和が出てから、overflowの判定、飽和値の選択と、muxが1段加わる。加算器はキャリーの伝搬が一番遅いので、そのあとに判定とmuxが続く。速くしたい場合は、キャリーの伝搬と並行してoverflowだけを先に求める（最上位のキャリーインと出力キャリーのXORでsigned overflowが分かる）などの工夫がある。

**要素幅の切り替え（RVVの`vsaddu` / `vsadd`）**：64 bitの加算器を、8 bit×8要素や16 bit×4要素として使うには、要素の境界でキャリーを切る。境界ごとに「キャリーを次へ渡すかどうか」を選ぶANDゲートを入れ、各要素の最上位bitでそれぞれoverflowを判定して飽和muxを要素ごとに持つ。今回の1要素の回路を、境界のキャリーを切れるように並べた形になる。

## 最終RTLについて

RTLは[problems/day49/solution.sv](../problems/day49/solution.sv)、testbenchは[problems/day49/tb.sv](../problems/day49/tb.sv)に置いてある。

## まとめと今後の検証

1つの加算器`a + (b ^ sub) + sub`から、4通りのoverflowが検出できる。unsignedはキャリー（減算は極性が逆）、signedは`a`と`bx`の符号と和の符号で判定する。`-b`を先に作らないことで、`0 - (-128)`のような特別な場合も自然に扱える。

**Verilatorのlint（`--lint-only -Wall`）はエラーなしで通した。Issueの仕様と決定事項をもとに別に作成したself-checking testbenchを実行し、すべて通った。** `WIDTH=2, 4, 8`では`a`、`b`、`sub`、`is_signed`の全組み合わせ（8ではIssueの表も）、`WIDTH=16, 32`では境界値の総当たりと境界付近を狙ったランダムを、64 bitの整数で計算した参照モデルと比べた。加算器が1か所であること、キャリーと符号bitからoverflowを求めていることは、RTLを読んで確認した。
