# Wasm のデコードと MIR のメモリ使用量

Alpine を起動する `unspin-vm` で、Wardite だけを差し替えて比較した。VM 起動直後の物理メモリは 5,752 MiB から 1,790 MiB に減った。削減幅は 3,962 MiB（68.9%）。最大の要因は、命令ごとに確保していた配列を関数単位にまとめたことだった。

## デコード済み Wasm 命令をどう小さくしたか

例として `i32.const 40`、`i32.const 2`、`i32.add`、`end` の4命令を考える。
従来は各命令に5要素の配列を作り、さらにその中に引数用の配列を持っていた。引数のない加算と終了にも空配列が必要だった。

```ruby
[
  [:i32,     :i32_const, [40], nil, nil],
  [:i32,     :i32_const, [2],  nil, nil],
  [:i32,     :i32_add,   [],   nil, nil],
  [:default, :end,       [],   nil, nil]
]
```

[新しいデコーダ](../lib/wardite/load.rb) は、VM へのロード時に関数ごとの `TranslationBody` に3本の配列を作る。

```ruby
@codes  = [:i32_const, :i32_const, :i32_add, :end]
@ends   = [1, 2, 2, 2]
@values = [40, 2]
```

`@ends` は各命令までに出現した引数の累計。2番目の命令が読む範囲は `@values[1...2]` で、引数は `[2]`。3番目の `i32.add` は `@values[2...2]` に相当し、引数がない。範囲ごとに配列を切り出すと再び割り当てが増えるため、デコーダと MIR 変換器でそれぞれ作業用配列を使い回す。

[変換器](../lib/wardite/efflorescence/translator.rb) は命令名で処理を選び、ブロックの対応と実行時の分岐先を自分で計算する。そのため名前空間や `else` と `end` の位置を各命令に持たせる必要がない。デコーダでは開始位置のスタックを使って構造を引き続き検査する。

| 今回の unkernel.wasm | 実測 |
| --- | ---: |
| ファイル全体 | 13,346,400 B |
| コード節 | 7,472,812 B |
| 関数定義 | 15,849 |
| Wasm 命令 | 3,812,108 |
| 引数が0個 / 1個 / 2個の命令 | 1,236,319 / 2,155,939 / 419,850 |
| 引数の延べ要素数 | 2,995,639 |

この入力の命令本体と引数を表す配列は、従来の `3,812,108 × 2 = 7,624,216` 個に対し、新形式で `15,849 × 3 = 47,547` 本になる。これは表現から計算した数で、作業領域、ブロックの型、可変長の分岐表、MIR などの配列は別にある。浮動小数点のビット列や複数メモリの指定も元の精度で保持する。

## どの段階まで何を残すか

1. **ロード時**に命令をまとめて保持し、呼び出されない関数も検証する。コード節を単独で読む場合、定数式、MIR キャッシュヒットはそれぞれ従来の読み方を保つ。
2. **各関数の MIR 変換が完了したら**、変換に使った3本の配列とブロック一覧への参照を外す。元の命令バイト列とロード時点の型情報を残す。`CodeBody#body` は指定された関数だけを従来の形式に戻し、以降は同じ変更可能な配列を返す。
3. 通常の遅延準備では、**初回呼び出しまで** [MIR の命令](../lib/wardite/efflorescence/ir.rb) を命令長と整数の並びにまとめる。可変長の `call` と `br_table` も扱える。[初回の最適化](../lib/wardite/efflorescence/function_preparer.rb) は作業コピーに展開し、失敗しても元の命令から再試行できる。
4. **バイトコード生成後**は、検査用の最適化済み MIR も同じ形式にまとめる。VM は通常どおりバイトコードを実行する。`Function#instructions` を呼ぶと検査用の配列を復元する。MIR2 のファイル形式は変えていない。

元バイト列を残す分のコストと、初回の最適化や検査で展開するコストがある。全関数を検査した場合は、展開された配列が保持される。Spinel のアロケータ、ゲストの RAM 設定、データディスクは変更していない。

## Alpine の起動

Apple M3 Pro（36 GiB）、macOS 27.2.1 arm64、低電力モードは計測前後ともオフ。Spinel `2fd3bb6c2`、Apple Clang 21、`-O2 --jobs=2 --split-parts=6`。
[unspin e0467fd](https://github.com/udzura/unspin/tree/e0467fd) と [wardite-unkernel v0.2.0](https://github.com/udzura/wardite-unkernel/tree/v0.2.0) を固定。ゲストは Alpine 3.24.4、1 CPU、128 MiB。`SPINEL_WORKERS=2`、`WARDITE_MIR_WORKERS=1` は unspin の既定値。MIR キャッシュ、スナップショット、MIR JIT は使用していない。

各段階で事前に起動を確認し、新しい作業ディレクトリとディスクで順序を変えて各3回計測した。表は中央値。macOS の `footprint` で VM プロセス単体の `phys_footprint` と、起動完了時点までの `phys_footprint_peak` を取得した。起動時間はホスト名設定とプロビジョニングを含む `unspin up` の経過時間。ゲストの RAM は VM プロセスの値に含まれる。

| 段階 | 起動直後 MiB | ピーク MiB | コマンド実行後 MiB | 起動 秒 |
| --- | ---: | ---: | ---: | ---: |
| main 9cae8e6 | 5,751 | 5,814 | 5,753 | 9.717 |
| #127 デコード配列の集約 | 2,896 | 2,896 | 2,896 | 8.904 |
| #128 変換済みの関数から解放 | 2,517 | 2,517 | 2,518 | 8.822 |
| #129 初回呼び出しまで MIR を集約 | 1,911 | 2,010 | 1,912 | 8.515 |
| #130 バイトコード生成後の MIR も集約 | 1,788 | 1,886 | 1,788 | 8.631 |

この段階比較後に、コード節を単独で読む API の互換性を修正した。修正後の `7292a93` を再ビルドし、事前起動の後、main と順序を入れ替えて再度3回ずつ測定した。

| 指標 | main | 修正後 | 削減率 |
| --- | ---: | ---: | ---: |
| 起動直後の物理メモリ | 5,752 MiB | 1,790 MiB | 68.9% |
| 起動中のピーク | 5,815 MiB | 1,886 MiB | 67.6% |
| コマンド実行後 | 5,754 MiB | 1,791 MiB | 68.9% |
| 起動時間 | 9.843 秒 | 8.325 秒 | 15.4% |

起動直後の範囲は 5,751–5,753 MiB と 1,788–1,792 MiB。起動時間は 9.830–11.549 秒と 8.267–9.167 秒で試行数も少ないため、速度は参考値とする。各回で初期設定のメッセージ、ホスト名、保存したファイルの内容、Alpine のバージョンとメモリ情報を取得し、VM を停止した。長時間の利用や GUI は今回の計測対象に含めていない。

別途 `unspin` の `test/lifecycle` でコンソールの再接続、再起動後のデータ保持、プロビジョニング失敗時の停止も検証した。MIR 変換の worker 数を2にした起動でも、ゲスト内のコマンド実行と停止を確認した。

## GC 管理下の容量

上記とは別に、main と第4段の計測用ビルドを各1回実行した。ホストのインポート設定時、`load_from_buffer` の直後、最初のシェルプロンプトで `GC.stat` を採取し、後者2か所では `GC.start` 後にも記録した。通常版に強制 GC は追加していない。

| 段階 | main MiB | 第4段 MiB |
| --- | ---: | ---: |
| パース直後、強制 GC なし | 1,814.8 | 405.0 |
| ロード直後、強制 GC 後 | 2,599.4 | 501.4 |
| プロンプト表示時、強制 GC 後 | 2,645.3 | 554.8 |

最後の時点の `heap_live_slots` は 12,914,018 から 484,885 に減った。GC 管理下の容量と OS が報告する物理メモリには集計対象と測定条件の差がある。両者の差をすべて断片化や回収可能な容量とはみなせない。

## 一時的な割り当ても含めた場合

main と互換性修正後の通常バイナリで、`SPINEL_ALLOC_REPORT=1 SPINEL_ALLOC_SITES=1 SPINEL_GC_STATS=1` を設定した。上と同じ起動、ゲストコマンド4回、停止までを各1回実行し、`unspin-vm` の割り当て箇所別カウンターをクラスごとに合計した。

| クラス | main 累計個数 | 修正後 累計個数 |
| --- | ---: | ---: |
| Array | 33,209,720 | 24,107,404 |
| Wardite::Efflorescence::Instruction | 3,495,082 | 3,495,149 |

Array の累計は約910万個（27.4%）減った。この値にはデコードに使ったものに加えて、最適化やゲストの実行中に作られてすぐ不要になった配列も含まれる。MIR の命令オブジェクトは変換中に一度作るため、累計はほぼ変わらない。各関数の変換直後と最適化後に整数列へまとめることで、同時に保持するオブジェクトを減らした。ゲストの実行経路は試行ごとに少し変わりうる。

## その他の入力と互換性

同じ Spinel で Wardite CLI をビルドし、上と同じ worker 数、キャッシュなしで測定した。プロセスごとのピークは macOS の `/usr/bin/time -l` の `peak memory footprint` を MiB に換算した。各ビルドを1回ウォームアップしてから順番を入れ替え、プロセス全体の中央値を比較した。

| 入力 | 回数 / 版 | ピーク MiB | 経過時間 | 出力 |
| --- | ---: | ---: | ---: | --- |
| [既存の Ruby 4.0.9 Wasm](efflorescence-mir-build-validation-and-decoding-results.md) | 3 | 5,489.15 → 2,548.38 | 4.162 → 3.270 秒 | 両方とも `4.0.9` と `42` |
| [i32_mix.wat](../benchmark/i32_mix.wat) の `call_mix` 200万回 | 5 | 5.89 → 5.86 | 57.61 → 57.02 ms | 両方とも `I32(-587397026)` |

別の Ruby 4.0.9 ビルド（SHA-256 の先頭 `cb740da111ff`）は main と変更後の両方で `Wardite::StackExhausted` となり、上の集計から除外した。今回の変更では呼び出しスタックの上限を変更していない。

`test/support/mir_generation_digest.rb` の matrix モードで、整数演算、呼び出し、メモリ、浮動小数点など7入力を各30設定で比較した。公開用のデコード結果、最適化前の MIR、実行用 IR とバイトコードについて、スクリプトが集計する値はすべて一致した。

## 再現手順

[測定値と入力のハッシュ](../benchmark/results/wasm-memory-2026-12-22.json) に各試行を実行順で記録した。段階比較の `lowered` と診断用の `lowergc` は `eb38603`、互換性修正後の `final` と CLI の `wardite` は `7292a93`。CLI の `base` と診断用の `basegc` は `9cae8e6`。

使い捨ての unspin チェックアウトで `./setup` を実行する。次にリポジトリのルートで、比較する Wardite のチェックアウトを `WARDITE_SRC` に指定して実行する。

```sh
export CC=/usr/bin/clang SPINEL_WORKERS=2 WARDITE_MIR_WORKERS=1
cp -R "$WARDITE_SRC/lib/" vendor/packages/wardite-1.5.0-rc1/lib/
spin build unspin-vm -- -O2 --jobs=2 --split-parts=6
root="$PWD"
work=$(mktemp -d)
cp examples/alpine/Unfile "$work/"
cd "$work"
"$root/unspin" up
pid=$(pgrep -f "$root/build/bin/unspin-vm")
footprint -p "$pid"
"$root/unspin" exec hostname
"$root/unspin" exec cat /home/user/welcome.txt
"$root/unspin" exec cat /etc/alpine-release
"$root/unspin" exec cat /proc/meminfo
footprint -p "$pid"
"$root/unspin" halt
```

CLI の比較は Wardite の各チェックアウトで以下のように実行した。`RUBY_WASM` には上記の Ruby 4.0.9 のファイルを指定する。

```sh
export CC=/usr/bin/clang SPINEL_WORKERS=2 WARDITE_MIR_WORKERS=1
make spinel SPINELFLAGS="-O2 --jobs=2 --split-parts=6"
wasm-tools parse benchmark/i32_mix.wat -o build/mix.wasm
/usr/bin/time -l build/wardite --no-wasi --invoke call_mix -- build/mix.wasm 2000000 123
/usr/bin/time -l build/wardite -- "$RUBY_WASM" --disable-gems -e 'puts RUBY_VERSION; puts 6*7'
```
