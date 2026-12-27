# 半導体フロントエンド設計100本ノック (59) RISC-V CSR Bank + Illegal Access Check

半導体フロントエンド設計100本ノック、第59問。

CSRは、割り込みの許可や例外の飛び先などを入れる、CPUの制御用レジスタである。今回は4本だけのCSRを作り、RISC-VのCSR命令による読み書きと、許されないアクセスの検出を実装する。

計算そのものはORとANDだけで終わる。考えるところは、**その命令は書き込むのか**と、**そのアクセスは許されるのか**の2つである。

課題の詳細は[Day59 Issue](https://github.com/msyksphinz-self/semiconductor-frontend-100knocks/issues/59)。

## 今回の問題

### 対象のCSR

| address | 名前 | 書き込めるbit | reset値 |
|---|---|---|---|
| `0x304` | `mie`（割り込みの許可） | `0x0000_0888` | 0 |
| `0x305` | `mtvec`（例外の飛び先） | `0xFFFF_FFFD` | 0 |
| `0x340` | `mscratch`（自由に使える） | `0xFFFF_FFFF` | 0 |
| `0xF14` | `mhartid`（コア番号） | なし（読み出し専用） | `HART_ID` |

### 命令

CSR命令は、1命令で古い値を読み、新しい値を書く。`rdata`には書き込み前の値を組合せ回路で出し、レジスタは次のposedgeで変わる。

| `csr_op` | 命令 | 書き込む値 | 書き込む条件 |
|---|---|---|---|
| `01` | CSRRW | `wdata` | 常に書く |
| `10` | CSRRS | `old`と`wdata`のOR（1のbitを立てる） | `rs1_is_zero=0` |
| `11` | CSRRC | `old`と`~wdata`のAND（1のbitを消す） | `rs1_is_zero=0` |

書き込めないbitは、今の値を保つ。

### 不正なアクセス

`csr_valid=1`で、次のどれかに当てはまれば`illegal=1`とする。そのときは`rdata=0`とし、レジスタも変えない。

1. `csr_op`が`00`
2. 実装されていないaddress
3. 特権が足りない
4. 読み出し専用のCSRに書き込もうとした

```systemverilog
module csr_bank #(
  parameter logic [31: 0] HART_ID = 32'h0
) (
  input  logic         clk,
  input  logic         rst_n,
  input  logic         csr_valid,
  input  logic [ 1: 0] csr_op,
  input  logic [11: 0] csr_addr,
  input  logic [31: 0] wdata,
  input  logic         rs1_is_zero,
  input  logic [ 1: 0] priv,
  output logic [31: 0] rdata,
  output logic         illegal
);
```

## addressに書いてある決まり

3番と4番の判定に、CSRごとの表はいらない。CSRのaddressに、必要な情報が埋め込まれているからである。

| bit | 意味 |
|---|---|
| `[11:10]` | `11`なら読み出し専用 |
| `[9:8]` | 必要な特権レベル（`00`=U、`01`=S、`11`=M） |

`mhartid`の`0xF14`は、上位4 bitが`1111`なので、「M modeだけが使える、読み出し専用のCSR」だと分かる。`mie`の`0x304`は`0011`で、「M modeだけが使える、読み書きできるCSR」である。

## 0を書くことと、書かないこと

CSRRSで`wdata`が0なら、ORを取っても値は変わらない。では、書き込んだことにするのか、しないのか。

RISC-Vでは、値ではなく**レジスタの番号**で決める。source registerが`x0`なら読むだけ、`x0`以外なら、中身がたまたま0でも書き込みとして扱う。

`mie`や`mscratch`では、どちらでも結果は同じになる。違いが出るのは、読み出し専用の`mhartid`である。読むだけなら合法、書き込もうとすれば不正になる。

値で決めると、同じ命令が、レジスタの中身によって不正になったりならなかったりする。番号で決めれば、命令をdecodeした時点で分かる。

CSRRWは、`x0`を指定しても「0を書く」という意味になる。そこで、書き込むかどうかは次の1本にまとまる。

```systemverilog
assign w_is_write = (csr_op == 2'b01) | (csr_op[1] & ~rs1_is_zero);
```

最終RTLに命令を順に与えた結果が、次の波形である。`HART_ID`は5にした。

![CSR命令を順に実行した波形](figures/day59-csr-wave.png)

- **cycle 0**：CSRRSでbit 3を立てる。`rdata`は書き込み前の`0x80`で、`mie`は次のcycleに`0x88`になる。
- **cycle 2**：全bitに1を書いても、変わるのは書き込めるbitだけなので、`mie`は`0x888`になる。
- **cycle 3**：U modeからの書き込みは不正になる。`rdata`は0で、`mie`も変わらない。
- **cycle 4とcycle 5**：どちらもCSRRSで、`wdata`は0である。違うのは`rs1_is_zero`だけだが、cycle 4は合法、cycle 5は不正になる。
- **cycle 6**：CSRRWは`rs1_is_zero=1`でも書き込みなので、不正になる。

## 「書き込む」と「不正」を分ける

最初は、addressごとの`case`の中で、`w_is_wr_illegal`という1つの信号を決めていた。

```systemverilog
// 途中の版
12'h305: begin rdata = r_mtvec;    ... w_is_wr_illegal = ~rs1_is_zero; end
12'h340: begin rdata = r_mscratch; ... w_is_wr_illegal = ~rs1_is_zero; end
12'hf14: begin rdata = r_mhartid;  ... w_is_wr_illegal = 1'b1; end
```

この信号には、「書き込む命令か」と「それが許されないか」が混ざっている。その結果、`mtvec`への普通の書き込みが不正になり、`mhartid`は読むだけでも不正になっていた。

2つを分けると、`illegal`は仕様に書いてある4つの条件を、そのまま並べた式になる。

```systemverilog
assign illegal = csr_valid & ((csr_op == 2'b00) |
                              ~w_is_impl |
                              (priv < csr_addr[ 9: 8]) |
                              ((csr_addr[11:10] == 2'b11) & w_is_write));
```

`w_is_impl`は、そのaddressのCSRがあるかどうかを表す。レジスタを更新する条件は`csr_valid & ~illegal & w_is_write`で、こちらも読んだとおりの意味になる。

## lintが先に見つけていた

信号を分けた直後の版は、まだ不合格だった。`w_is_impl`を宣言して式でも使ったのに、値を入れる行を書き忘れていたのである。

代入のない信号の初期値は、シミュレーションではseedごとに乱数で決めていた。0になったseedでは、最初のresetの確認からすべてのアクセスが不正になる。1になったseedでは、実装済みのCSRへのアクセスはすべて正しく動き、未実装のaddressを調べるところまで来て、はじめて失敗した。

もし、4つのCSRだけを試すtestbenchだったら、seedによっては合格していた。一方、lintは実行する前から、行番号まで付けて指摘していた。

```text
%Warning-UNDRIVEN: Signal is not driven: 'w_is_impl'
```

[Day56](day56-axil-regs.md)でも、同じ間違いを同じ警告が見つけていた。`UNDRIVEN`は、残してよい警告ではない。

## 考察

**`mtvec`のMODE**：`mtvec`の下位2 bitは、飛び先の決め方を表すMODEで、使えるのは0と1だけである。bit 1を常に0にしておけば、何を書いても、読み出される値は必ず使える値になる。このように、どんな値を書いてもよいが、読むと正しい値だけが返る性質を、WARL（Write Any Values, Reads Legal Values）と呼ぶ。

**`rd=x0`のCSRRW**：RISC-Vでは、CSRRWの書き込み先が`x0`なら、CSRを読んではいけないと決めている。読むだけで何かが起きるCSRのためである。今回の4本には読み出しの副作用がなく、入力にも`rd`の情報がないので、このモジュールでは扱っていない。

**パイプラインに入れるとき**：CSRへの書き込みは、後から取り消しにくい。前の命令が例外を起こすかもしれないうちは書けないので、Out-of-Orderのコアでは、その命令が最も古くなってから実行するのが簡単である。`illegal`は、不正命令の例外としてパイプラインに渡す。

**CSRが増えたとき**：読み出しは、12 bitのaddressの比較と大きなmuxになる。addressはdecodeの段で分かるので、そこで先に選択信号を作っておけば、読み出しの段が軽くなる。

## 最終RTLについて

RTLは[problems/day59/solution.sv](../problems/day59/solution.sv)、testbenchは[problems/day59/tb.sv](../problems/day59/tb.sv)に置いてある。

`mhartid`は値が変わらないので、レジスタにせず`HART_ID`を直接選んでもよい。CSRRSとCSRRCの計算には`rdata`を使っているが、`illegal`を通る前の`w_old`を使えば、組合せ回路の経路が短くなる。どちらも動作は変わらない。

## まとめ

CSR命令は、「書き込む命令か」と「許されるか」を別々に求めると、仕様の文章がそのまま式になる。書き込むかどうかは、`wdata`の値ではなく、`rs1`が`x0`かどうかで決まる。

**Verilatorのlint（`--lint-only -Wall`）はエラーなしで通した。Issueの仕様をもとに別に作成したself-checking testbenchを、3種類の`HART_ID`でそれぞれ8 seed実行し、すべて通った。** reset値、Issueの表、書き込めないbit、CSRと命令と特権の組み合わせ、全4096 address、`csr_valid=0`、ランダムな命令列を参照モデルと比べ、毎cycle、全CSRの値も確認した。
