# 半導体フロントエンド設計100本ノック (54) FIFO on a Synchronous-read SRAM

半導体フロントエンド設計100本ノック、第54問。

今回は、データをSRAMに置くFIFOを設計した。これまでのFIFOはFFの配列だったので、addressを決めれば同じcycleにデータが読めた。実際のSRAM macroは**読み出しに1 cycleかかる**。この1 cycleを隠して、これまでと同じready/validのまま毎cycle popできるようにするのが今回の主題である。

課題の詳細は[Day54 Issue](https://github.com/msyksphinz-self/semiconductor-frontend-100knocks/issues/54)。

## 今回の問題

### 仕様

- `DEPTH`は2のべき乗で4以上。容量はちょうど`DEPTH` entry。
- `push_ready`は、格納数が`DEPTH`未満のとき1。pop側の状態には依存させない。
- `pop_valid=1`の間、`pop_data`は先頭のデータで、受理まで保持する。
- pushのcycleを0として、前のデータがすべてpopされていれば、cycle 2までに`pop_valid=1`で見える。
- 2 entry以上あり続ける間は、毎cycle popできる。
- データの格納には、Issueで与えられた`sram_1r1w`を変更せずに1個使う。データ全体をFFに複製してはならない。
- resetはactive-lowの非同期reset。

SRAMのモデルは次のとおり。同じaddressを同時に読み書きすると、古いデータが返る。

```systemverilog
always_ff @(posedge clk) begin
    if (we) mem[waddr] <= wdata;
    if (re) rdata <= mem[raddr];   // read-first: same address returns old data
end
```

## 必要になる前に読んでおく

popされてから次のaddressを渡すと、データが来るまで1 cycle空く。これでは2 cycleに1個しか出せない。

そこで、FIFOを2つの場所に分けて考える。

```text
push → [ SRAM ] → (読み出し) → [ 出口に1個 ] → pop
        r_val_cnt個              pop_valid
```

出口が空いているか、このcycleに空くなら、SRAMから次の1個を取り出して出口に置いておく。これがprefetchである。

```systemverilog
assign pop_from_sram_valid = (r_val_cnt != 'h0) & (~pop_valid | w_pop_fire);
```

`r_val_cnt`は、SRAMに残っていてまだ取り出していない個数である。

## 出口のレジスタは、SRAMの`rdata`そのもの

最初は、SRAMから出たデータを受ける`pop_data`のFFを別に置いていた。しかし、SRAMの`rdata`はそれ自体がFFの出力なので、これでは2段になる。

- 読み出しを要求したcycleに取り込むと、まだ古い`rdata`を取ってしまう。
- 1 cycle待ってから取り込むと、見えるのがcycle 3になり、「cycle 2まで」を満たせない。

`rdata`をそのまま`pop_data`にし、取り出すときだけ`re=1`にすれば、どちらも解決する。`re=0`の間は`rdata`が変わらないので、stall中の保持もSRAMの出力がやってくれる。

```systemverilog
sram_1r1w #(.WIDTH(WIDTH), .DEPTH(DEPTH)) u_sram (
  .clk   (clk                ),
  .we    (w_push_fire        ),
  .waddr (r_wr_sram_addr     ),
  .wdata (push_data          ),
  .re    (pop_from_sram_valid),
  .raddr (r_rd_sram_addr     ),
  .rdata (pop_data_from_sram )
);

always_ff @ (posedge clk, negedge rst_n) begin
  if (!rst_n) begin
    pop_valid <= 1'b0;
  end else begin
    if (w_pop_fire) begin
      pop_valid <= pop_from_sram_valid;
    end else if (pop_from_sram_valid) begin
      pop_valid <= 1'b1;
    end
  end
end

assign pop_data = pop_data_from_sram;
```

## 容量を数える

SRAMから取り出したデータは、もう`r_val_cnt`に入っていない。`r_val_cnt`だけで満杯を判定すると、出口の1個の分だけ余計に受理して、`DEPTH + 1`個入ってしまう。

```systemverilog
assign push_ready = ((r_val_cnt + pop_valid) != DEPTH);
```

## 波形で追ってみる

`DEPTH=4`でシミュレーションした。

![SRAM FIFOの波形](figures/day54-sram-fifo-wave.png)

- **1個だけpush（緑）**：cycle 0で`A0`を書く。cycle 1で`r_val_cnt=1`になり、読み出しを要求する。cycle 2で`rdata`に`A0`が出て、`pop_valid=1`になる。
- **連続（青）**：毎cycle、出口が空くのと同時に次を取り出しているので、`pop_valid`が途切れない。
- **stall（赤）**：`pop_ready=0`の間は`re=0`になり、`A4`が保持される。その間もpushは続き、cycle 12では、SRAMに3個、出口に1個の合計4個で満杯になる。`A8`は受理されない。
- **満杯での再開（cycle 13）**：popが成立しても、同じcycleの`push_ready`は0のままである。`push_ready`をpop側に依存させない、という仕様どおりの動きになっている。

## 間違えたところ

**popしてから読んでいた**：最初の版は、popが成立したcycleに読み出しを要求していた。出てくるデータが、ちょうど1つずつ遅れた。

**出口のレジスタが1段多かった**：上で書いたとおり。

**pushと取り出しが同時の場合を忘れた**：`case`に`2'b11`がなく、SRAMの読み書きは行われるのにaddressが2つとも進まなかった。次のpushが、今書いたデータを上書きしていた。

**出口の1個を数えていなかった**：`push_ready`を`r_val_cnt`だけで決めていた。

## 考察

**同じaddressの同時読み書き**：空のFIFOにpushするcycleが危ない。書き込むaddressと次に読むaddressが同じだからである。今回は、読み出しを`r_val_cnt != 0`のときだけにしている。`r_val_cnt`は、前のcycleまでに書き終わったデータだけを数えているので、同時に読み書きすることは起きない。

**read回数とpower**：毎cycle次のaddressを渡して読み続ける方法でも、同じ動作は作れる。ただ、空のときやstall中も読むことになる。今回の形は、1個のデータにつき1回しか読まない。

**timingの改善**：`pop_ready`から`re`へ組合せのパスがあり、そのままSRAMの制御入力に入る。SRAMはsetup時間が長めなので、ここが厳しくなりやすい。出口を2個以上持てる構成にすれば、`pop_ready`を見ずに先読みを決められるが、cycle 2までに見せるには、SRAMの出力を直接出す経路も残す必要がある。

**FF実装との比較**：Day11のFF配列は、読み出しが組合せなので制御が簡単で、浅いFIFOに向いている。深くなると、FFの面積と読み出しのmuxが大きくなる。SRAMは1 bitあたりの面積がずっと小さいが、周辺回路の分があるので、小さい容量では得にならない。

## 最終RTLについて

RTLは[problems/day54/solution.sv](../problems/day54/solution.sv)、testbenchは[problems/day54/tb.sv](../problems/day54/tb.sv)に置いてある。

## まとめ

SRAMの読み出しの1 cycleは、必要になる前に取り出しておけば隠せる。SRAMの`rdata`を出口のレジスタとして使えば、データ用のFFを1つも足さずに済む。

**Verilatorのlint（`--lint-only -Wall`）はエラーなしで通した。Issueの仕様をもとに別に作成したself-checking testbenchを、`DEPTH=4, 8, 16`（`WIDTH=32`）と`WIDTH=1`（`DEPTH=8`）でそれぞれ8 seed実行し、すべて通った。** 容量、`push_ready`がpopに依存しないこと、cycle 2までに見えること、毎cycleのpop、満杯や空に近い状態での同時push/pop、長いstall、途中のreset、ランダムな入力での順序を確認した。`sram_1r1w`を1個だけ使い、データをFFに複製していないことは、RTLを読んで確認した。
