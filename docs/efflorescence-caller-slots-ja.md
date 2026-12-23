# Ruby Wasm 起動時のフレームサイズとメモリ使用量

Ruby 4.0.9（`3e93b23afc`、Wasm の SHA-256 先頭 `cb740da111ff`）を既定の Prism で起動すると、従来は54フレームで `StackExhausted` になった。上限を超えたのは呼び出し元が合わせて使うレジスタの枠数（スロット数）だった。1フレームが大きいと、浅い再帰でもこの上限に達する。

今回、起動が完了するまでの最大スロット数は **538,100 → 39,279（92.7%減）** になった。旧上限でビルドした同じバイナリで、スロットの再利用を切ると失敗し、有効にすると起動できることを確認した。

## 同じ上限で再現する

```sh
export SPINEL_WORKERS=2 WARDITE_MIR_WORKERS=1 WARDITE_MIR_JIT=0
make spinel SPINELFLAGS="-O2 --jobs=2 --split-parts=6 -D WARDITE_MAX_CALLER_SLOTS=524288"
wasm=ruby-wasm32-wasi/usr/local/bin/ruby
build/wardite --mir-disable reuse -- "$wasm" --disable-gems -e 'puts RUBY_DESCRIPTION; puts 6 * 7'
build/wardite -- "$wasm" --disable-gems -e 'puts RUBY_DESCRIPTION; puts 6 * 7'
```

`--mir-disable reuse` を指定した実行は `call stack exhausted (MAX_CALLER_SLOTS, frames 54/8192, caller slots 535326/524288, function 2707)` で終了する。次のコマンドでは `+PRISM` と `42` を確認できる。535,326 は中断した時点の値で、538,100 は上限を引き上げて最後まで実行したときの最大値。

- [#131](https://github.com/udzura/wardite/pull/131) で既定値を 524,288 から 1,048,576 に変更した。この数のスロットを事前確保する処理はない。上限に達するとトラップする。フレーム数の上限は従来どおり 8,192。ビルド時の `-D` に正の整数を指定できる。
- [#132](https://github.com/udzura/wardite/pull/132) で直接呼び出しと間接呼び出しの両方に、制限名、現在値、上限、関数番号を追加した。
- [#133](https://github.com/udzura/wardite/pull/133) で、同じ基本ブロック内で寿命が重ならない数値の一時値を、同じ型のスロットに割り当てた。
- 最終段では前方分岐をまたぐ値も対象にした。各ラベルに飛び込む最も手前の命令を調べ、定義を飛び越えて読み出しに到達できる場合は、その値に専用の枠を残す。後方分岐の両端を境界として扱い、ループの次の周回で読む値も保護する。

[再利用の処理](../lib/wardite/efflorescence/temporary_slots.rb) は引数とローカルを除いて256枠以上の関数で動く。定数、参照型、複数回書かれる値は再利用しない。同じ命令で読む値と書く値には別の枠を使う。例外処理を含む関数は対象外。命令と副表の参照を書き換えた後に、既存の `compact_registers!` が未使用の枠を除去する。MIR2 のコード版を 28 → 29 → 30 と更新した。古いキャッシュは再作成される。既存の `.wmir` は元の Wasm から再コンパイルする必要がある。

## フレームの内訳

| Ruby 4.0.9 起動 | 上限・診断のみ | 基本ブロック内 | 前方分岐にも対応 |
| --- | ---: | ---: | ---: |
| 呼び出し元の最大スロット数 | 538,100 | 62,310 | 39,279 |
| 関数2707の1フレーム | 20,991 | 2,123 | 1,202 |
| フレーム新規作成時に複製したスロットの合計 | 993,575 | 191,583 | 156,983 |
| 新規フレーム数 | 1,090 | 1,090 | 1,090 |

この Wasm の関数2707は起動中に23個のフレームを必要とした。関数番号はビルドに依存する。スロット数の減少率をプロセス全体のメモリ削減率に換算することはできない。

上の表だけは計測用ビルドを使った。[VM](../lib/wardite/efflorescence/vm.rb) の直接・間接呼び出しで、末尾呼び出しを除き、上限判定直前の `frame.caller_slots + registers.size` の最大値を集計した。[Frame](../lib/wardite/efflorescence/ir.rb) の初期化で `function.initial_registers.dup` の要素数を数えた。プールから再利用したフレームは複製に含まない。

## 通常ビルドでの計測

Apple M3 Pro、36 GiB、macOS 27.2.1 arm64。低電力モードは前後ともオフ。Spinel `2fd3bb6c2`、Apple Clang 21。上の手順から `-D` を外し、スナップショットと JIT を無効にした。ビルドやテストと並行した予備計測と、スリープを挟んだ計測は除外した。[個別の測定値、コミット、バイナリサイズ](../benchmark/results/caller-slots-2026-12-22.json) も参照。

Ruby の比較元には同じ入力が起動できる #131 を使った。各条件で別プロセスを起動し、順序を入れ替えながら予備1回、本計測3回の中央値を取った。ピークは macOS の `/usr/bin/time -l` が報告する `peak memory footprint`。経過時間にはプロセス起動を含む。

| Ruby の MIR2 キャッシュ | #131 ピーク MiB | #133 ピーク MiB | 最終段ピーク MiB | #131 → 最終段の経過時間（秒） |
| --- | ---: | ---: | ---: | ---: |
| 無効 | 2,189.11 | 1,928.55 | 1,940.85 | 3.612 → 3.528 |
| 生成 | 4,289.52 | 4,050.86 | 3,954.74 | 7.372 → 7.257 |
| 復元 | 918.66 | 719.84 | 710.28 | 0.625 → 0.588 |

ピークはキャッシュ無効時に 11.3%、生成時に 7.8%、復元時に 22.7% 減った。キャッシュファイルは 80,614,861 → 75,085,342 バイト。生成時のピークが最も大きい。#133 と最終段を比較すると、キャッシュ無効時は 12.3 MiB 増え、復元時間も約16 ms 延びた。

```sh
cache=$(mktemp -d)
code='puts RUBY_VERSION; puts 6*7'
/usr/bin/time -l build/wardite -- "$wasm" --disable-gems -e "$code"
for state in miss hit; do
  WARDITE_TRACE=1 /usr/bin/time -l build/wardite --mir-cache "$cache" -- "$wasm" --disable-gems -e "$code"
done
```

キャッシュは各版・各回で空のディレクトリを作り、生成と復元をトレースで区別した。すべての実行で `4.0.9` と `42` が一致した。別ビルド（SHA-256 先頭 `1e6953362fd6`）を含む2種類で、Spinel の `-e`、`require_relative`、`exit 7` の標準出力と終了コードを Wasmtime 49.0.0 と照合した。

### 再帰と小さな入力

予備1回の後、各5回の中央値。キャッシュ無効。再帰は [回帰テスト](../test/cruby/efflorescence_temporary_slots_test.rb) と同じ320個の前方分岐を持つ関数を、深さ800で2回呼び出して和を返す。Wasmtime と同じ `1152800` を返した。呼び出し元の最大スロット数は #132 と #133 がともに 260,804、最終段が 4,804 だった。

| 関数と引数 | #131 ms | #133 ms | 最終段 ms | #131 → 最終段ピーク MiB |
| --- | ---: | ---: | ---: | ---: |
| 再帰 `run 800` | 22.971 | 22.803 | 15.009 | 13.47 → 10.00 |
| [i32_mix](../benchmark/i32_mix.wat) `call_mix 2000000 123` | 58.581 | 58.006 | 57.886 | 5.88 → 5.88 |
| [i64_m4](../benchmark/i64_m4.wat) `alu 1000000 123` | 36.669 | 35.536 | 36.298 | 5.89 → 5.91 |
| [float_m5](../benchmark/float_m5.wat) `float_alu 300000 123` | 153.656 | 160.230 | 157.725 | 6.34 → 6.38 |
| [i64_m4](../benchmark/i64_m4.wat) `memory 1000000 123` | 42.234 | 42.870 | 43.028 | 5.89 → 5.94 |
| [i32_call_arities](../benchmark/i32_call_arities.wat) `call_three 500000 123` | 15.671 | 15.692 | 15.952 | 6.08 → 6.09 |

再帰の実行時間は #131 から 34.7% 短縮した。他の5件の差は −1.2% から +2.6% の範囲で、浮動小数点、メモリ書き込み、関数呼び出しの中央値は増えた。各版の観測範囲は重なっている。

<details>
<summary>再帰入力の作成と実行</summary>

```sh
ruby <<'RUBY'
File.write("rec.wat", <<~WAT)
(module
  (func $sum (param i32) (result i32)
    local.get 0
    if (result i32)
      local.get 0
      #{'block local.get 0 br_if 0 end i32.const 1 i32.add ' * 320}
      local.get 0 i32.const 1 i32.sub call $sum i32.add
    else i32.const 0 end)
  (func (export "run") (param i32) (result i32)
    local.get 0 call $sum local.get 0 call $sum i32.add))
WAT
RUBY
wasm-tools parse rec.wat -o rec.wasm
/usr/bin/time -l build/wardite --no-wasi --invoke run -- rec.wasm 800
```

</details>

### unspin での Alpine 起動

[前回の手順](efflorescence-wasm-memory-ja.md#再現手順) で unspin `e0467fd`、wardite-unkernel `0.2.0`、Alpine 3.24.4 を固定した。Wardite のライブラリだけを差し替え、毎回新しいディスクで `unspin up --quiet` を実行した。ホスト名、プロビジョニングしたファイル、Alpine の版、ゲストのメモリ情報を確認して停止した。VM プロセス単体の `phys_footprint` と `phys_footprint_peak` を採取し、各3回の中央値を比較した。

| 版 | 起動直後 MiB | 起動までのピーク MiB | コマンド実行後 MiB | コマンド実行までのピーク MiB | 起動 秒 |
| --- | ---: | ---: | ---: | ---: | ---: |
| #130 | 1,788 | 1,885 | 1,788 | 1,885 | 8.201 |
| 最終段 | 1,833 | 1,833 | 1,837 | 1,931 | 8.320 |

起動直後は **45 MiB（2.5%）増加** した。起動直後の範囲は #130 が 1,786–1,788 MiB、最終段が 1,831–1,837 MiB。起動完了までのピークは下がったが、コマンド実行まで含めると 46 MiB 増えた。追加の作業配列やメモリ回収の影響は切り分けていない。長時間の利用と GUI は今回の対象外。
