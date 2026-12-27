# giocci_julia

[日本語は後半にあります](#日本語)

## English

An Elixir app that draws a Julia set on an M5Stack CoreS3 running
[AtomVM](https://github.com/atomvm/AtomVM). It draws the same picture again and
again, alternating where the computation runs, so you can compare the speed:

- **LOCAL**: on the CoreS3 itself (AtomVM)
- **ENGINE**: on a Giocci Engine (BEAM), through
  [GiocciPlatform](https://github.com/biyooon-ex/giocci_platform)

The same Elixir module (`GiocciJulia.Calc`) runs in both places.

### Usage

- The app starts drawing on LOCAL right after boot, without waiting for the
  network. The picture is refined from 16×16 pixel blocks down to single pixels.
- A finished picture stays for 5 seconds. Then the app draws the next one,
  alternating LOCAL and ENGINE. There is nothing to operate.
- If the Engine is not ready when its turn comes, the app draws on LOCAL.
- If a computation on the Engine fails, the app redraws from the start on LOCAL
  and reconnects in the background. ENGINE is used again from its next turn
  after that.

| On the screen | Meaning |
| --- | --- |
| Outer border | orange: drawing, white: finished |
| Top-left square | green: LOCAL, purple: ENGINE |

### Results

Time to draw one picture down to single pixels:

| | LOCAL | ENGINE |
| --- | --- | --- |
| Total | 65.0 s | 10.5 s |
| Waiting for results (`calc_ms`) | 60.4 s | 6.5 s |
| of which computing (`worker_ms`) | 60.2 s | 0.07 s |
| Sending to the LCD (`lcd_ms`) | 4.4 s | 3.8 s |

ENGINE is about 6 times faster. Average of three runs each, measured on
2026-12-27: CoreS3 at 160 MHz without PSRAM; zenohd, Relay and Engine on a Mac in the same LAN.

Both sides compute 5 rows per request (93 requests per picture), so the number
of transfers to the LCD is the same.

### How it works

1. `GiocciJulia.Net` connects to Wi-Fi, registers with the Giocci Relay, and
   sends the module `GiocciJulia.Calc` to the Engine (`GiocciPico.save_module/2`).
2. `GiocciJulia.Renderer` asks for 5 rows at a time. `GiocciJulia.Compute` runs
   the same function `GiocciJulia.Calc.compute/1` in one of two places:
   - LOCAL: calls it directly on the CoreS3
   - ENGINE: has the Engine call it (`GiocciPico.exec_func/3`)
3. The result is rows of colored pixels that can be sent to the LCD as they are.

| Module | Role |
| --- | --- |
| `GiocciJulia` | Entry point (`start/0`) |
| `GiocciJulia.Calc` | Julia set computation and coloring; sent to the Engine |
| `GiocciJulia.Compute` | Runs a request on LOCAL or ENGINE |
| `GiocciJulia.Renderer` | Progressive drawing and timing |
| `GiocciJulia.View` | Mapping between pixels and the complex plane |
| `GiocciJulia.UI` | Order of drawing and markers |
| `GiocciJulia.Net` | Wi-Fi and Giocci connection |
| `GiocciJulia.Board`, `Lcd`, `Border` | CoreS3 power, LCD, border |

### Requirements

- M5Stack CoreS3
- Elixir 1.20.3 / Erlang/OTP 28, and esptool
- AtomVM with zenoh-pico: the ESP32-S3 ZIP of
  [ZenohexPico v0.1.0-alpha.5](https://github.com/biyooon-ex/zenohex_pico/releases)
- For ENGINE: zenohd 1.10.2, and GiocciRelay and GiocciEngine from the
  `v0.7.0-alpha.3` tag of GiocciPlatform, on a host the CoreS3 can reach over
  Wi-Fi (2.4 GHz)

### Setup

#### 1. Flash AtomVM

In the directory extracted from the ZIP (this overwrites the factory firmware):

```sh
esptool --chip esp32s3 --port <port> --baud 921600 write-flash $(cat flash_args | tr '\n' ' ')
```

#### 2. Copy exavmlib.avm

Copy only `avm_deps/exavmlib.avm` from the ZIP to `avm_deps/` in this
repository. The other files are not needed, and with them the app does not fit
in its 1 MB partition.

#### 3. Store the Wi-Fi settings

The app reads them from the NVS of AtomVM. Write them once from a small AtomVM
app:

```elixir
:esp.nvs_put_binary(:atomvm, :sta_ssid, "<SSID>")
:esp.nvs_put_binary(:atomvm, :sta_psk, "<password>")
```

#### 4. Start zenohd, the Relay and the Engine

Get GiocciPlatform (it uses Elixir 1.19.6 / OTP 28):

```sh
git clone -b v0.7.0-alpha.3 https://github.com/biyooon-ex/giocci_platform.git
```

To run without Docker, add these lines to the end of
`apps/giocci_relay/config/config.exs`:

```elixir
import_config "giocci_relay.exs"
config :giocci_relay, zenoh_config_file_path: Path.expand("zenoh.json5", __DIR__)
```

Do the same in `apps/giocci_engine/config/config.exs`, with `relay` replaced by
`engine`. Then run each of these in its own terminal, in this order:

```sh
zenohd
```

```sh
cd apps/giocci_relay
mix deps.get
ZENOHD_CONNECT_ENDPOINTS=tcp/127.0.0.1:7447 mix run --no-halt
```

```sh
cd apps/giocci_engine
mix deps.get
ZENOHD_CONNECT_ENDPOINTS=tcp/127.0.0.1:7447 mix run --no-halt
```

#### 5. Build and flash the app

```sh
mix deps.get
PORT=<port> ZENOHD_CONNECT_ENDPOINT=tcp/<host>:7447 mix flash
```

`<host>` is the address of zenohd as seen from the CoreS3. It is embedded at
compile time. Without it, the app runs on LOCAL only.

### Serial output

At 115200 bps, one line per drawing stage:

```text
M,frame=2,where=engine,stage=1,reqs=48,calc_ms=3397,worker_ms=59,lcd_ms=1609,stage_ms=5068,total_ms=10475
```

| Key | Meaning |
| --- | --- |
| `frame` | Drawing number since boot |
| `where` | `local` or `engine` |
| `stage` | Block size in pixels (16, 8, 4, 2, 1) |
| `reqs` | Number of requests |
| `calc_ms` | From request to result (includes communication on ENGINE) |
| `worker_ms` | Computing and coloring, measured by `GiocciJulia.Calc` itself |
| `lcd_ms` | Sending pixels to the LCD |
| `stage_ms`, `total_ms` | Time of the stage, and since the drawing started |

Before the first picture on ENGINE, the app computes the same rows in both
places and prints whether they match: `verify: ... local == engine`.

### Tests

The parts that do not depend on the hardware are tested on the host with
`mix test`.

### License

Apache-2.0, see [LICENSE](LICENSE).

---

## 日本語

[AtomVM](https://github.com/atomvm/AtomVM) を動かした M5Stack CoreS3 に、
ジュリア集合を描く Elixir のアプリです。計算する場所を交互に替えながら同じ絵を
繰り返し描くので、速さを比べられます。

- **LOCAL**：CoreS3 自身（AtomVM）
- **ENGINE**：[GiocciPlatform](https://github.com/biyooon-ex/giocci_platform) を
  通して使う Giocci の Engine（BEAM）

どちらでも、同じ Elixir のモジュール（`GiocciJulia.Calc`）が動きます。

### 使い方

- 起動すると、ネットワークを待たずに LOCAL で描き始めます。16×16 画素の
  ブロックから 1 画素まで、だんだん細かくなります。
- 描き終わった絵を 5 秒見せたあと、LOCAL と ENGINE で交互に描き続けます。
  操作は要りません。
- ENGINE の番に Engine の準備ができていなければ、LOCAL で描きます。
- Engine での計算が失敗すると、LOCAL で最初から描き直し、その裏でつなぎ直します。
  つながれば、次の ENGINE の番からまた使います。

| 画面のしるし | 意味 |
| --- | --- |
| 外側の枠 | オレンジ：描画中、白：描き終わり |
| 左上の四角 | 緑：LOCAL、紫：ENGINE |

### 測った結果

1 画素の細かさまで 1 枚を描く時間です。

| | LOCAL | ENGINE |
| --- | --- | --- |
| 全体 | 65.0 秒 | 10.5 秒 |
| 結果を待った時間（`calc_ms`） | 60.4 秒 | 6.5 秒 |
| そのうち計算（`worker_ms`） | 60.2 秒 | 0.07 秒 |
| LCD への送信（`lcd_ms`） | 4.4 秒 | 3.8 秒 |

ENGINE は約 6 倍速くなりました。2026-12-27 に 3 回ずつ測った平均です。CoreS3 は
160 MHz で PSRAM なし、zenohd と Relay と Engine は同じ LAN の Mac で動かしました。

1 回の依頼はどちらも 5 行（1 枚で 93 回）なので、LCD へ送る回数は同じです。

### しくみ

1. `GiocciJulia.Net` が Wi-Fi につなぎ、Giocci の Relay に登録して、モジュール
   `GiocciJulia.Calc` を Engine に送ります（`GiocciPico.save_module/2`）。
2. `GiocciJulia.Renderer` が 5 行ずつ計算を頼みます。`GiocciJulia.Compute` は、
   同じ関数 `GiocciJulia.Calc.compute/1` を、どちらかの場所で実行します。
   - LOCAL：CoreS3 の上で直接呼ぶ
   - ENGINE：Engine に呼んでもらう（`GiocciPico.exec_func/3`）
3. 結果は、LCD にそのまま送れる色付きの画素の行で返ります。

| モジュール | 役割 |
| --- | --- |
| `GiocciJulia` | 入口（`start/0`） |
| `GiocciJulia.Calc` | ジュリア集合の計算と色付け。Engine に送るモジュール |
| `GiocciJulia.Compute` | 依頼を LOCAL か ENGINE で計算する |
| `GiocciJulia.Renderer` | 段階描画と計時 |
| `GiocciJulia.View` | 画素と複素平面の対応 |
| `GiocciJulia.UI` | 描く順番と画面のしるし |
| `GiocciJulia.Net` | Wi-Fi と Giocci への接続 |
| `GiocciJulia.Board`、`Lcd`、`Border` | CoreS3 の電源、LCD、枠 |

### 必要なもの

- M5Stack CoreS3
- Elixir 1.20.3 / Erlang/OTP 28 と esptool
- zenoh-pico を組み込んだ AtomVM：
  [ZenohexPico v0.1.0-alpha.5](https://github.com/biyooon-ex/zenohex_pico/releases)
  の ESP32-S3 用の ZIP
- ENGINE を使うには：zenohd 1.10.2 と、GiocciPlatform のタグ `v0.7.0-alpha.3` の
  GiocciRelay と GiocciEngine。CoreS3 から Wi-Fi（2.4 GHz）で届くホストで動かします

### 準備

#### 1. AtomVM を書き込む

ZIP を展開したディレクトリで実行します（出荷時のファームウェアは上書きされます）。

```sh
esptool --chip esp32s3 --port <port> --baud 921600 write-flash $(cat flash_args | tr '\n' ' ')
```

#### 2. exavmlib.avm をコピーする

ZIP の `avm_deps/exavmlib.avm` だけを、このリポジトリの `avm_deps/` にコピー
します。ほかのファイルは不要で、入れるとアプリが 1 MB の領域に収まりません。

#### 3. Wi-Fi の設定を書き込む

アプリは AtomVM の NVS から設定を読みます。小さな AtomVM のアプリから、一度だけ
書き込んでおきます。

```elixir
:esp.nvs_put_binary(:atomvm, :sta_ssid, "<SSID>")
:esp.nvs_put_binary(:atomvm, :sta_psk, "<password>")
```

#### 4. zenohd、Relay、Engine を動かす

GiocciPlatform を取ってきます（Elixir 1.19.6 / OTP 28 を使います）。

```sh
git clone -b v0.7.0-alpha.3 https://github.com/biyooon-ex/giocci_platform.git
```

Docker を使わずに動かすには、`apps/giocci_relay/config/config.exs` の最後に
次の行を足します。

```elixir
import_config "giocci_relay.exs"
config :giocci_relay, zenoh_config_file_path: Path.expand("zenoh.json5", __DIR__)
```

`apps/giocci_engine/config/config.exs` にも、`relay` を `engine` に変えて同じ
行を足します。そのあと、次の 3 つをこの順に、別々のターミナルで動かします。

```sh
zenohd
```

```sh
cd apps/giocci_relay
mix deps.get
ZENOHD_CONNECT_ENDPOINTS=tcp/127.0.0.1:7447 mix run --no-halt
```

```sh
cd apps/giocci_engine
mix deps.get
ZENOHD_CONNECT_ENDPOINTS=tcp/127.0.0.1:7447 mix run --no-halt
```

#### 5. アプリをビルドして書き込む

```sh
mix deps.get
PORT=<port> ZENOHD_CONNECT_ENDPOINT=tcp/<host>:7447 mix flash
```

`<host>` は、CoreS3 から見た zenohd のアドレスです。コンパイル時に埋め込みます。
指定しなければ LOCAL だけで動きます。

### シリアルの出力

115200 bps で、描画の段階ごとに 1 行出します。

```text
M,frame=2,where=engine,stage=1,reqs=48,calc_ms=3397,worker_ms=59,lcd_ms=1609,stage_ms=5068,total_ms=10475
```

| キー | 意味 |
| --- | --- |
| `frame` | 起動してから何回目の描画か |
| `where` | `local` か `engine` |
| `stage` | ブロックの大きさ（画素。16, 8, 4, 2, 1） |
| `reqs` | 依頼の回数 |
| `calc_ms` | 依頼してから結果が届くまで（ENGINE では通信を含む） |
| `worker_ms` | `GiocciJulia.Calc` 自身が測った、計算と色付けの時間 |
| `lcd_ms` | LCD に画素を送った時間 |
| `stage_ms`、`total_ms` | その段階の時間と、描き始めてからの時間 |

最初に ENGINE で描く前に、同じ行を両方で計算し、一致したかを出します
（`verify: ... local == engine`）。

### テスト

ハードウェアに依存しない部分は、ホストで `mix test` を実行して試せます。

### ライセンス

Apache-2.0（[LICENSE](LICENSE)）
