# giocci_julia

ジュリア集合を M5Stack CoreS3（AtomVM）に描く Elixir アプリ。計算を CoreS3 でした
場合（LOCAL）と、Giocci の Engine（BEAM）に任せた場合（ENGINE）を、タップで
切り替えて比べる。Qiita の記事で説明するための、小さなサンプル。

## Claude への指示

- 各ターンの最後のメッセージ（報告・質問・説明）は必ず日本語で書く。
  作業途中の短い経過報告は英語でもよい
- git の操作（commit、push、branch など）はユーザーが行う。Claude はファイルの
  編集だけをする（読むだけの git コマンドはよい）
- `mise exec -- mix ...` で動かす（シェルの PATH では別の OTP が先に見つかる
  ことがある）
- 実装はすべて Elixir。C の NIF は使わない
- 計算ワーカー（`GiocciJulia.Calc`）は AtomVM と BEAM の両方で動くコードにする
  （`String`、`Regex`、Elixir の `Logger` を使わない）。AtomVM には
  `Process.get/put` がないので `:erlang.get/put` を使う
- 計算対象・表示・操作を変えたり増やしたりするときは、実装の前にユーザーに確かめる
- このリポジトリは公開する。Wi-Fi の SSID、パスワード、IP アドレス、地名などの
  個人の情報を書かない。アドレスは `<host>` のように書く
- 記事で説明するアプリなので、量を増やさず、読みやすさを優先する

## 仕様

- 図は c = -0.8 + 0.156i のジュリア集合 1 つだけ。320x240、横幅 3.2、原点が中央、
  最大 64 回の反復、Q12 の固定小数点
- 16 → 8 → 4 → 2 → 1 画素の段階描画
- 起動すると、ネットワークを待たずに LOCAL で描き始める。Engine の準備ができたら、
  同じ依頼を両方で計算して比べ、`verify:` の行を出す
- タップで LOCAL と ENGINE を入れ替え、最初から描き直す（描画の途中でも同じ）。
  Engine の準備ができる前は切り替えない
- Engine での計算が失敗したら、LOCAL に戻して描き直す
- しるし: 外側の枠（描画中 = オレンジ、描き終わり = 白）、左上の四角
  （緑 = LOCAL、紫 = ENGINE）、切り替えを受けたタップの場所に白い四角

## 設計

- `GiocciJulia.Calc` は Engine に送られるので、使う処理をすべてこの中に置く。
  LCD にそのまま送れる画素の行（色付け済み）で返す
- **1 回の依頼は LOCAL も ENGINE も 5 行**。LCD へ送る回数をそろえ、計算を任せた
  効果だけを比べるため。5 行（3200 バイト）は、ESP32 が Zenoh で 1 回に受け取れる
  約 3.9 KB に収まる大きさ
- 計算は別のプロセスで始め（`Compute.start/2`）、`Renderer` は結果とタップを同じ
  `receive` で待つ。LOCAL の 5 行の計算は約 2 秒かかることがあり、終わるのを待つと
  タップへの反応が遅れるため
- LOCAL の計算をやめるときは、`Supervisor.terminate_child/2` と `restart_child/2` で
  ワーカーを入れ替える。`exit` で落として再起動に任せると、続けてタップしたときに
  再起動の回数の上限を超える
- 画面の更新と `IO.puts` は `start/0` を呼んだプロセスで行う（spawn したプロセスの
  出力はシリアルに出ないことがある）

## ビルド

- Elixir 1.20.3 / OTP 28。Mix のターゲットは既定で `avm_esp32`（`mix.exs` の `cli/0`）
- 準備と書き込みの手順は README.md。書き込むポートは環境変数 `PORT` で変える
- `avm_deps/` に置くのは `exavmlib.avm` だけ（全部入れると main.avm の領域 1MB に
  収まらない）。リポジトリには入れない
- ホストのテスト: `mise exec -- mix test`
