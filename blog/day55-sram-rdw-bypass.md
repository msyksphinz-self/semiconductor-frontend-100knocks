# 半導体フロントエンド設計100本ノック (55) SRAM Read-During-Write Bypass

半導体フロントエンド設計100本ノック、第55問。

SRAMの同じaddressを、同じcycleに読み書きしたら何が返るか。答えはmacroによって違い、古いデータ、新しいデータ、不定のいずれかになる。Day54のFIFOでは、この状況が起きないように避けた。今回は起きてもよいことにして、古いデータを返すSRAMの外側に回路を足し、**必ず新しいデータが返る**ようにする。

課題の詳細は[Day55 Issue](https://github.com/msyksphinz-self/semiconductor-frontend-100knocks/issues/55)。

## 今回の問題

### 仕様

- `re=1`のposedgeの次のcycleに、`rdata`が読み出し結果になる（latency 1）。
- `we=1`かつ`re=1`かつ`waddr == raddr`なら、`rdata`はそのcycleの`wdata`を返す。
- それ以外は、SRAMの読み出し結果をそのまま返す。
- `re=0`のcycleの次は、直前の読み出し結果を保持する。bypassで返した値も保持し、その間に同じaddressへ書き込まれても変わらない。
- bypass用のFFは定数個。Issueで与えられた`sram_1r1w`は変更しない。
- resetはactive-lowの非同期resetで、bypass用の制御FFだけを初期化する。最初の読み出しまでの`rdata`は不定扱い。

```systemverilog
module sram_rdw_bypass #(
    parameter int unsigned WIDTH = 32,
    parameter int unsigned DEPTH = 16
) (
    input  logic                     clk,
    input  logic                     rst_n,
    input  logic                     we,
    input  logic [$clog2(DEPTH)-1:0] waddr,
    input  logic [WIDTH-1:0]         wdata,
    input  logic                     re,
    input  logic [$clog2(DEPTH)-1:0] raddr,
    output logic [WIDTH-1:0]         rdata
);
```

## muxはFFの後ろにしか置けない

最初は、memoryの配列を自分で書いて、`rdata`のFFに入れる前に選んでいた。

```text
最初の版  :  mem[raddr] ─┐
             wdata ──────┴ mux → [FF] → rdata
```

動作は正しく、testbenchも全部通った。しかし、これは題材を外している。SRAM macroの中は変えられず、`rdata`のFFはmacroの中にある。だから、足せるのはFFの後ろだけである。

```text
SRAM macro:  [ mem[raddr] → FF ] ─┐
               sram_1r1wの中      ├ mux → rdata
             覚えておいたwdata ───┘
```

選ぶのが1 cycle後になるので、そのときには`we`も`waddr`も`wdata`も別の値になっている。そこで、「bypassするか」と「bypassするデータ」の2つをFFに覚えておく。

## RTL

```systemverilog
always_ff @ (posedge clk, negedge rst_n) begin
  if (!rst_n) begin
    rdata_d1_valid <= 1'b0;
    rdata_d1       <= 'h0;
  end else begin
    if (re) begin
      rdata_d1       <= wdata;
      rdata_d1_valid <= we && (raddr == waddr);
    end
  end
end

assign rdata = rdata_d1_valid ? rdata_d1 : rdata_from_sram;
```

（仕様では、resetするのは制御FFだけなので、`rdata_d1`のresetは本来いらない。`rdata_d1_valid=0`の間は使われない値なので、動作には影響しない。）

大事なのは、2つのFFを**`re=1`のときだけ**更新することである。SRAMの`rdata`は`re=0`なら保持される。足したFFも同じ条件で保持しないと、出口のmuxだけが切り替わってしまう。

## 波形で追ってみる

Issueの期待動作の表をシミュレーションした。address 3には、最初に`A`が入っている。オレンジのマスがbypassした値である。

![bypassの波形](figures/day55-rdw-wave.png)

- **cycle 1**：address 3に`B`を書きながら、同じaddress 3を読む。SRAMが返すのは古い`A`だが、次のcycleの`rdata`は`B`になる。
- **cycle 2**：読み出しはなく、address 3に`C`を書く。`rdata`は`C`でも`A`でもなく、直前の結果の`B`を保つ。
- **cycle 4**：address 5に書きながらaddress 3を読む。addressが違うので、SRAMの`C`がそのまま出る。

## 間違えたところ

**SRAMを使っていなかった**：上で書いたとおり。testbenchは出力しか見ないので、この違いは検出できない。RTLを読んで分かる種類の間違いである。

**bypassした値が保持されなかった**：次の版では、一致したときだけ選択信号を1にして、それ以外は0に戻していた。「それ以外」には、性質の違う2つの場合が混ざっている。

| 場合 | 選択信号 |
|---|---|
| `re=1`で、bypassしない | 0にする |
| `re=0` | 変えない |

`re=0`でも0に戻していたので、波形のcycle 3で、`B`を保つはずがSRAMの古い`A`に戻っていた。

## このresetは必要か

作り終えてから、`rst_n`はいらないのではないか、と気になった。

試しに、resetをまったく使わないコピーをtestbenchにかけると、全部通った。選択信号が不定でも困るのは最初の読み出しより前だけで、そこは仕様で不定扱いになっている。最初の`re=1`の後は、必ず正しい値が入る。FIFOの個数のように、「最初に決まった値でないと誤動作する」という役割がないのである。

それでも制御FFをresetしておく利点はある。resetしないと、シミュレーションでは最初の読み出しまで選択信号がXになり、後段へ広がって本物のバグと見分けにくくなる。1 bitだけなので、費用もほとんどかからない。

## 考察

**read pathのtiming**：muxはSRAMの出力の後ろに入る。SRAMは、clockからデータが出るまでの時間が長めなので、そこにmux 1段が加わるのは厳しいことがある。addressの比較は前のcycleに終わらせてFFに入れてあるので、読み出しの経路に比較器は入らない。

**byte write enable**：書いたbyteだけが新しいデータで、残りはSRAMの値のままになる。選択信号をbyteごとに持ち、byteごとにmuxで選ぶ必要がある。

**ほかのmacroへの移植性**：一致したときはSRAMの出力を使わないので、同時読み書きで古いデータを返すmacroでも、不定を返すmacroでも、この回路はそのまま正しく動く。新しいデータを返すmacroなら、回路は不要になる。

## 最終RTLについて

RTLは[problems/day55/solution.sv](../problems/day55/solution.sv)、testbenchは[problems/day55/tb.sv](../problems/day55/tb.sv)に置いてある。

## まとめ

SRAMの外側でbypassするには、「一致したか」と「書いたデータ」を1 cycle覚えておき、FFの後ろで選ぶ。覚えた値は、SRAMの`rdata`と同じ条件で保持する。

**Verilatorのlint（`--lint-only -Wall`）はエラーなしで通した。Issueの仕様をもとに別に作成したself-checking testbenchを、`DEPTH=2, 4, 16`（`WIDTH=32`）と`WIDTH=1`（`DEPTH=4`）でそれぞれ8 seed実行し、すべて通った。** Issueの表、全addressでのbypass、別addressの同時読み書き、`we=0`でのaddressの一致、`re=0`の間の保持、ランダムな読み書き、途中のresetを、write-firstの参照モデルと比べて確認した。`sram_1r1w`を使っていることと、足したFFが定数個であることは、RTLを読んで確認した。
