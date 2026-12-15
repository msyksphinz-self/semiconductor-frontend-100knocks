# 半導体フロントエンド設計100本ノック (51) Sequential Divider (restoring, RISC-V rules)

半導体フロントエンド設計100本ノック、第51問。

今回は順序回路の除算器を設計してみた。1 cycleに商を1 bitずつ決めるrestoring除算で、RISC-Vの`DIV` / `DIVU` / `REM` / `REMU`の結果規則（0除算やoverflowの扱い）に合わせる。

正直に書くと、最初は「1 bitずつ割り算する」基本的なやり方を忘れていた。筆算を思い出し、4 bitの例を手で追うところから始めて、32 bitの回路に組み上げた。

課題の詳細は[Day51 Issue](https://github.com/msyksphinz-self/semiconductor-frontend-100knocks/issues/51)。

## 今回の問題

### 仕様

- 32 bitの被除数`dividend`、除数`divisor`から、32 bitの`quotient`と`remainder`を同時に出す。
- `is_signed=1`なら両方を2の補数として扱う。
- 商は0方向へ切り捨て。剰余の符号は被除数と同じ。`dividend = quotient × divisor + remainder`が常に成り立つ（下の例外を除く）。
- 例外的な入力の結果は次のとおり。トラップは発生させない。

| 条件 | `quotient` | `remainder` |
|---|---|---|
| 0除算（signed / unsigned共通） | `FFFF_FFFF` | `dividend` |
| signedのoverflow（`8000_0000 / FFFF_FFFF`） | `8000_0000` | `0` |

- `in_valid && in_ready`で取り込む。`in_ready`はidleのときだけ1。
- 受理のcycleを0とし、1〜32 cycleで1 bitずつ処理する。`/`、`%`は使わない。
- 例外的な入力も含め、すべての入力でcycle 33に`out_valid=1`を出す。`out_ready`で受理されるまで保持し、受理の次のcycleにidleへ戻る。
- resetはactive-lowの非同期reset。

Issueの決定事項で、試し引きは1 cycleに1回とし、絶対値に直す方式の符号反転（受理時のオペランド、出力時の商と剰余）は別に持ってよい、と決めている。

```systemverilog
module seq_divider (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        in_valid,
    output logic        in_ready,
    input  logic [31:0] dividend,
    input  logic [31:0] divisor,
    input  logic        is_signed,
    output logic        out_valid,
    input  logic        out_ready,
    output logic [31:0] quotient,
    output logic [31:0] remainder
);
```

## 1 bitずつ割り算するとは

基本は、小学校で習う筆算の割り算と同じである。`157 ÷ 12`なら、上の桁から1桁ずつ下ろしてきて、「12が何回入るか」を決める。

| 下ろした数 | 12が何回入るか | 商の桁 | 残り |
|---:|---:|---:|---:|
| 1 | 0回 | 0 | 1 |
| 15 | 1回 | 1 | 3 |
| 37 | 3回 | 3 | 1 |

2進数では、各桁の「何回入るか」が0回か1回しかない。だから**割る数を引けるなら1、引けないなら0**と決めるだけで済む。

4 bitの`13 ÷ 3`（`1101 ÷ 0011`）で追うと、次のようになる。

| 回 | 部分剰余を左へずらし、次のbitを下ろす | 3を引けるか | 商のbit | 新しい部分剰余 |
|---:|---|---|---:|---:|
| 1 | 1 | 1 − 3 < 0 → いいえ | 0 | 1 |
| 2 | 3 | 3 − 3 = 0 → はい | 1 | 0 |
| 3 | 0 | 0 − 3 < 0 → いいえ | 0 | 0 |
| 4 | 1 | 1 − 3 < 0 → いいえ | 0 | 1 |

商は`0100` = 4、余りは1である。引けないときは、引く前の値に戻す（restore）ので、restoring除算と呼ぶ。

途中で、「割る数を右へずらしていく」のか「被除数を左へずらしていく」のか混乱した。どちらも被除数を上の桁から見ていて、割る数と被除数のどちらを動かすかが違うだけである。割る数を右へずらすと引き算が64 bit幅になるので、回路では割る数を固定し、部分剰余と被除数を左へずらす。

## レジスタの並べ方

64 bitのレジスタを、上半分が部分剰余、下半分が被除数になるように並べる。

```text
        [63:32]          [31:0]
      +-----------+---------------+
初期  |     0     | 被除数(絶対値) |
      +-----------+---------------+
      部分剰余       被除数 → 商に置き換わっていく
```

1 cycleで、レジスタ全体を左へ1つずらす。被除数の最上位bitが部分剰余の最下位へ「下りる」。上の33 bitで試し引きをし、空いた最下位に商のbitを入れる。32回くり返すと、上半分が余り、下半分が商になる。

```systemverilog
always_comb begin
  w_shifted = {r_a_unsigned, 1'b0};
  w_trial   = w_shifted[64:32] - {1'b0, r_b_unsigned};
  if (!w_trial[32]) begin
    w_a_next = {w_trial[31: 0],   w_shifted[31: 1], 1'b1};   // 引けた
  end else begin
    w_a_next = {w_shifted[63:32], w_shifted[31: 1], 1'b0};   // 引けない: 戻す
  end
end
```

部分剰余は除数より小さいが、左へずらして1 bit足すと除数の2倍近くになる。そのため試し引きは33 bitで行う。

## 符号と例外

符号付きは、受理のときに絶対値に直し、符号を覚えておく。

```systemverilog
r_a_minus           <= is_signed & dividend[31];
r_b_minus           <= is_signed & divisor [31];
r_a_unsigned[63:32] <= 'h0;
r_a_unsigned[31: 0] <= is_signed & dividend[31] ? ~dividend + 'h1 : dividend;
r_b_unsigned        <= is_signed & divisor [31] ? ~divisor  + 'h1 : divisor;
```

出力のときに符号を戻す。商は被除数と除数の符号が違えば負、余りは被除数の符号に合わせる。

```systemverilog
assign quotient  = r_b_unsigned == 'h0 ? 'hFFFF_FFFF :
                   r_a_minus ^ r_b_minus ? ~r_a_unsigned[31: 0] + 'h1 : r_a_unsigned[31: 0];
assign remainder = r_a_minus ? ~r_a_unsigned[63:32] + 'h1 : r_a_unsigned[63:32];
```

2つの例外は、どちらもこの流れの中で自然に正しい値になる。

**0除算**：除数0の試し引きは常に引けるので、32回後に商の絶対値は全部1、部分剰余は被除数の絶対値になる。商は`r_b_unsigned == 0`の判定で`FFFF_FFFF`を優先し、余りは符号を戻すと元の`dividend`になる。元の`dividend`を別に覚えておく必要はない。

**signedのoverflow**：`8000_0000`の絶対値`~x + 1`は`8000_0000`のままだが、符号なしの数としては正しく2^31を表している。`2^31 ÷ 1`で商`8000_0000`、余り0、符号は負×負で反転しないので、そのまま`8000_0000`、`0`になる。特別扱いは要らない。

## 波形で追ってみる

上のRTLをシミュレーションした。上の段は符号なしの`13 ÷ 3`、下の段は符号付きの`-7 ÷ 2`である。cycle 4〜26は0をずらしているだけなので省略している。

![除算器の波形](figures/day51-divider-wave.png)

`trial >= 0 ?`はそのcycleの試し引きの判定で、その列の終わりのedgeで反映され、次の列に結果が出る。

**上の段（13 ÷ 3）**：cycle 1で`dq = 0000000D`（13）が入り、毎cycle左へずれていく。cycle 29で`D0000000`になり、13の4 bit `1101`が一番上に来る。cycle 29〜32で、このbitが1つずつ部分剰余に下りてくる。判定は「いいえ、はい、いいえ、いいえ」で、上の4 bitの表とまったく同じである。cycle 33で`dq = 00000004`、`rem = 1`になり、商4、余り1が出る。

**下の段（-7 ÷ 2）**：受理のときに絶対値`7`になる。cycle 29〜32の判定は「いいえ、いいえ、はい、はい」で、商の絶対値3、余り1になる。レジスタの中は絶対値のままで、出力で商が`-3`、余りが`-1`に戻っている。

どちらもcycle 33で`out_valid=1`になり、`out_ready`で受理された次のcycleに`in_ready=1`へ戻る。被除数が小さいと、32回のうち最初の28回はずらしているだけだということも分かる。

## 間違えたところ

**最初の版は試し引きになっていなかった**：被除数全体と除数を`>`で比べ、毎cycle同じ結果を商に入れていた。部分剰余という考え方が抜けていた。

**レジスタの並べ方**：一度は「割る数を右へずらす」見方と「部分剰余を左へずらす」見方が混ざり、上半分に被除数を入れて下半分と比べていた。

**引けたときと引けないときが逆**：`w_trial[32]`が1なのは引いた結果が負、つまり引けないときである。その次の版では、引けないときも部分剰余に`w_trial`を入れていて、restoreになっていなかった。

**入れる位置が1 bitずれていた**：被除数を`[30:0]`に入れていて、半分の値になり最上位bitを失っていた。

**回数**：カウンタが0〜32の33回で、cycle 34に終わっていた。

**0除算を飛ばした**：0除算ならEXECを飛ばしてすぐ結果を出すようにしたが、latency 33を満たさず、余りも0になった。上で書いたとおり、32回通せば正しい値になる。

**その他**：ポート名を`divided`と書いていた、enum型の状態に整数を代入していた。

## 規模を大きくしたときの考察

**加算器の幅**：試し引きの左側は「部分剰余を2倍して1 bit足した値」なので、除数の2倍近くになり、32 bitに収まらない。33 bitで引けば、最上位bitがそのまま「引けたか」の判定になる。

**restoringとnon-restoring**：restoringは、引けなかったときに引く前の値に戻す。non-restoringは戻さずに負のまま次へ進み、次のcycleで除数を足す。毎cycle「引くか足すか」のどちらか1回で済み、戻すためのmuxがなくなる。代わりに、最後に余りが負なら1回だけ補正が要る。

**先頭の0を飛ばす早期終了**：上の波形のとおり、被除数が小さいと最初の28回はずらしているだけである。LZC（先頭の0の数え上げ、Day31）で被除数の有効なbit数を数え、最初にまとめてずらせば、その分のcycleを省ける。平均のlatencyは大きく減るが、入力によってlatencyが変わるので、暗号処理などではtimingから値が漏れる問題がある。

**RISC-Vが除算でトラップしない理由**：例外を起こさずに決まった値を返せば、除算器と例外処理の間の配線や、パイプラインのflushが要らない。0除算を気にするソフトウェアは、除算の前に分岐でチェックすればよい。ハードウェアを簡単にし、必要なところだけソフトウェアで対処する、というRISC-Vの考え方が表れている。

## 最終RTLについて

RTLは[problems/day51/solution.sv](../problems/day51/solution.sv)、testbenchは[problems/day51/tb.sv](../problems/day51/tb.sv)に置いてある。

## まとめと今後の検証

restoring除算は筆算と同じで、上の桁から1 bitずつ下ろし、引けるなら1、引けないなら0と決める。回路では、部分剰余と被除数を1つのレジスタに並べて左へずらし、33 bitの試し引きを32回くり返す。符号は絶対値に直して最後に戻し、0除算とoverflowは、この流れの中で自然にRISC-Vの規則どおりの値になる。

**Verilatorのlint（`--lint-only -Wall`）はエラーなしで通した。Issueの仕様と決定事項をもとに別に作成したself-checking testbenchを8 seedで実行し、すべて通った。** testbenchは、cycle単位の参照モデルと`in_ready`、`out_valid`を毎cycle比べ、`out_valid=1`の間は`quotient`、`remainder`も比べる。Issueの表、signed / unsignedの境界値の全組、ランダムな入力、`dividend = quotient × divisor + remainder`と余りの大きさ、latencyがちょうど33 cycleであること、受理後の入力の変更、`out_ready=0`の間の保持、処理途中のresetを確認した。試し引きが1 cycleに1回で、`/`と`%`を使っていないことは、RTLを読んで確認した。
