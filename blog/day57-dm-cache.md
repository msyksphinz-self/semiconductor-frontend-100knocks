# 半導体フロントエンド設計100本ノック (57) Blocking Direct-mapped Cache

半導体フロントエンド設計100本ノック、第57問。

小さな読み出し専用のキャッシュを作る。CPUから読み出し要求を受け、データを持っていればすぐに返し、持っていなければメモリから取り寄せて返す。1件が終わるまで次の要求を受けない、blockingなキャッシュである。

作ってみて分かったのは、キャッシュは**間違っていても正しいデータを返せる**ということだった。

課題の詳細は[Day57 Issue](https://github.com/msyksphinz-self/semiconductor-frontend-100knocks/issues/57)。

## 今回の問題

### 構成

容量は1 KiB。1 lineは16 byte（4 word）で、64 lineある。direct-mappedなので、あるaddressのデータが入る場所は1か所に決まっている。

| bit | 名前 | 使い道 |
|---|---|---|
| `[31:10]` | tag | 目的のlineかどうかを比べる |
| `[9:4]` | index | 64 lineから1つを選ぶ |
| `[3:2]` | word | line内の4 wordから1つを選ぶ |
| `[1:0]` | なし | 無視する |

### 仕様

- `req_ready`は、idleのときだけ1。
- **hit**：要求を受理した次のcycleに`resp_valid=1`でデータを返す。
- **miss**：受理した次のcycleに`mem_req_valid=1`で、line先頭のaddressを出す。
- メモリからは、先頭のwordから順に4 word届く。間が空くことはあるが、止めることはできない。
- 4 word目を受け取ったposedgeで、tagとvalid bitを更新する。その次のcycleに、要求されたwordを返す。
- `resp_ready`が来るまで`resp_data`を保持する。
- resetはactive-lowの非同期reset。valid bitだけを0にし、tagとデータはresetしない。

```systemverilog
module dm_cache (
    input  logic        clk,
    input  logic        rst_n,
    // CPU
    input  logic        req_valid,
    output logic        req_ready,
    input  logic [31:0] req_addr,
    output logic        resp_valid,
    input  logic        resp_ready,
    output logic [31:0] resp_data,
    // Memory
    output logic        mem_req_valid,
    input  logic        mem_req_ready,
    output logic [31:0] mem_req_addr,
    input  logic        mem_resp_valid,
    input  logic [31:0] mem_resp_data
);
```

## 4つの状態

```text
        hit
IDLE ─────────────────────────→ RESP → IDLE
  └─ miss → MEM_REQ → REFILL ───↑
```

lineは、valid、tag、データ4 wordをまとめた構造体にした。

```systemverilog
typedef struct packed {
  logic                valid;
  logic [21: 0]        tag;
  logic [ 3: 0][31: 0] data;
} cache_line_t;
```

`data`を`logic [31:0] data[4]`と書くと、コンパイルエラーになる。`struct packed`の中には、unpacked配列を置けない。

## どのaddressを使うか

hitなら次のcycleに返すので、判定は受理するcycleのうちに終わらせる。このとき、要求のaddressはまだFFに入っていない。だから、hitの判定には入力の`req_addr`を使う。

```systemverilog
assign w_req_tag   = req_addr[31:10];
assign w_req_index = req_addr[ 9: 4];
```

受理した後は、`req_addr`が別の値に変わってもよい約束である。`MEM_REQ`から先は、受理のときに保存した`r_mem_addr`を使う。

refillで書くwordの位置だけは、addressではなくカウンタで決める。どのwordを要求されていても、メモリからは先頭から順に届くからである。

```systemverilog
r_cache_array[w_mem_index].data[r_resp_cnt] <= mem_resp_data;
```

返すデータは、hitでもmissでも配列から読む。missのときも、`RESP`に来たときには4 wordとも書き終わっているので、経路を分けなくてよい。

```systemverilog
assign resp_data  = r_cache_array[w_mem_index].data[w_mem_word];
```

## 必ずmissするキャッシュ

最初の版では、hitしたときの処理をこう書いていた。

```systemverilog
// 最初の版
if (/* hit */) begin
  r_state <= RESP;
end
r_state <= MEM_REQ;
```

同じ信号に`<=`で2回代入すると、後に書いた方が勝つ。hitでも`MEM_REQ`へ進むので、このキャッシュは絶対にhitしない。`else`に入れるのが正しい。

最初の版にはほかの間違いもあったので、最終RTLにこの間違いだけを入れて動かしてみた。`0x104`を読み、続けて同じlineの`0x108`を読む。

![必ずmissする版と最終版の波形](figures/day57-dm-cache-wave.png)

最終版は、2回目の要求に1 cycleで答える。間違えた版は、持っているはずのlineをもう一度取り寄せて、6 cycleかかっている。

ところが、返すデータは同じである。ランダムなaddressを読ませて比べると、次のようになった。

| | 読み出し | データの間違い | メモリへの要求 |
|---|---:|---:|---:|
| 最終版 | 4,002回 | 0回 | 3,019回 |
| 必ずmissする版 | 4,002回 | **0回** | 4,002回 |

毎回メモリから取り直すのだから、データが正しいのは当然である。**読んだ値だけを比べるテストでは、キャッシュがまったく働いていなくても合格する。** キャッシュの検証では、メモリへの要求の回数か、応答までのcycle数も見る必要がある。

## validを最後に立てる理由

仕様では、4 word目がそろうまでvalid bitを1にしない。書きかけのlineにhitすると困るから、という説明は分かりやすい。では、早く立てたら本当に壊れるのだろうか。

メモリに要求を出した時点で、tagとvalidを更新するように変えてみた。結果は、**testbenchに8 seedとも合格した**。refill中にresetする場合も含めて、外からは違いが見えない。

理由は、このキャッシュがblockingだからである。refillの間は`req_ready=0`なので、書きかけのlineを誰も読みに来ない。途中でresetされれば、valid bitはすべて0に戻る。

それでも最後に立てる方がよい。「validが1なら4 wordともそろっている」といつでも言えれば、ほかの部分の作り方に頼らずに済むからである。refill中にも別の要求を受け付けたり、途中で取り寄せを中止したりする作りに変えたとたん、早く立てる版は書きかけのデータを返すようになる。

## 考察

**配列を同期SRAMにすると**：今回の配列はFFなので、同じcycleのうちに読める。同期SRAMでは、addressを入れた次のcycleにtagが出てくるので、受理のcycleにはhitか分からない。受理とRESPの間にtagを比べる状態が1つ増え、hitの応答が1 cycle延びるのが素直な形である。比較の結果をそのまま`resp_valid`に出せば延ばさずに済むが、SRAMの読み出しと比較が1 cycleに直列に並ぶ。

**critical word first**：今回は、欲しいwordが先に届いても、4 word目まで待ってから返す。先に返せばCPUの待ち時間は短くなる。その代わり、応答とrefillの残りが同時に進むので、状態を1本の列では表せなくなる。欲しいwordから順に送ってもらうなら、メモリ側の対応もいる。

**non-blockingにすると**：missの処理中にも次の要求を受けるには、取り寄せ中のlineと、それを待っている要求を覚えておく表（MSHR）が必要になる。validを立てる順番が本当に効いてくるのは、ここからである。

## 最終RTLについて

RTLは[problems/day57/solution.sv](../problems/day57/solution.sv)、testbenchは[problems/day57/tb.sv](../problems/day57/tb.sv)に置いてある。

## まとめ

hitの判定には入力のaddress、その後は保存したaddressを使う。lineは、4 wordそろってから有効にする。

そして、キャッシュはデータが正しいだけでは、動いていることにならない。hitすべきところでhitしたかまで確かめて、はじめて検証したと言える。

**Verilatorのlint（`--lint-only -Wall`）はエラーなしで通した。Issueの仕様をもとに別に作成したself-checking testbenchを8 seed実行し、すべて通った。** Issueの表、全lineと全word、tagとindexの各bit、メモリ側の遅れと間隔、応答の保持、受理後のaddressの変化、refill中のreset、ランダムな読み出しを、cycle単位の参照モデルと比べて確認した。
