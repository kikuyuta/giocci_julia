defmodule GiocciJulia.Lcd do
  @moduledoc """
  CoreS3 の LCD（ILI9342C, 320x240）を SPI で動かす最小限のドライバ。

  ピン: SCK=G36, MOSI=G37, CS=G3, DC=G35
  （G35 は MISO と共用だが、ここでは書き込みしかしないので DC 専用に使う）

  色は RGB565（16 ビット、上位バイトが先）。
  """

  @compile {:no_warn_undefined, [:spi, :gpio]}

  import Bitwise

  @sclk 36
  @mosi 37
  @cs 3
  @dc 35

  @width 320
  @height 240

  # ESP32 の SPI DMA は 1 回の転送が 4092 バイトまで
  @chunk_pixels 2000
  # draw_rows/3 で 1 回に送る行数（6 行 x 640 バイト = 3840 バイト）
  @rows_per_write 6

  def width, do: @width
  def height, do: @height

  @doc "SPI を開いて LCD を初期化する。戻り値は以後の描画に使う。"
  def open do
    :gpio.set_pin_mode(@dc, :output)

    spi =
      :spi.open(
        bus_config: [sclk: @sclk, mosi: @mosi, peripheral: "spi2"],
        device_config: [
          lcd: [cs: @cs, clock_speed_hz: 40_000_000, mode: 0, address_len_bits: 0]
        ]
      )

    init(spi)
    spi
  end

  defp init(spi) do
    # ソフトウェアリセット
    cmd(spi, 0x01)
    :timer.sleep(120)
    # スリープ解除
    cmd(spi, 0x11)
    :timer.sleep(120)
    # ピクセル形式: 16 ビット/ピクセル
    cmd(spi, 0x3A, <<0x55>>)
    # メモリアクセス制御: BGR 順
    cmd(spi, 0x36, <<0x08>>)
    # 色反転 ON（CoreS3 のパネルはこれで正しい色になる）
    cmd(spi, 0x21)
    # 表示 ON
    cmd(spi, 0x29)
    :timer.sleep(20)
    :ok
  end

  @doc "RGB(各 0..255) を RGB565 に変換する。"
  def rgb(r, g, b) do
    (r &&& 0xF8) <<< 8 ||| (g &&& 0xFC) <<< 3 ||| b >>> 3
  end

  @doc "画面全体を塗る。"
  def fill(spi, color), do: fill_rect(spi, 0, 0, @width, @height, color)

  @doc "矩形を塗る。はみ出した部分は切り捨てる。"
  def fill_rect(spi, x, y, w, h, color) do
    x0 = max(x, 0)
    y0 = max(y, 0)
    x1 = min(x + w, @width) - 1
    y1 = min(y + h, @height) - 1

    if x1 >= x0 and y1 >= y0 do
      set_window(spi, x0, y0, x1, y1)
      send_pixels(spi, (x1 - x0 + 1) * (y1 - y0 + 1), color)
    end

    :ok
  end

  @doc """
  幅いっぱいの行を上から続けて描く。`rows` は `{1 行ぶんの画素（640 バイト）, 繰り返す行数}`
  のリスト。`y` から始め、画面の下にはみ出す分は描かない。

  SPI の 1 回の転送に `@rows_per_write` 行（3840 バイト）までまとめて送り、
  転送の回数を減らす（1 回ごとの手間が大きいため）。
  """
  def draw_rows(spi, y, rows) do
    h = Enum.reduce(rows, 0, fn {_row, n}, acc -> acc + n end)
    y1 = min(y + h, @height) - 1

    if y1 >= y do
      set_window(spi, 0, y, @width - 1, y1)
      :gpio.digital_write(@dc, :high)
      push_rows(spi, rows, y1 - y + 1, [], 0)
    end

    :ok
  end

  # left: まだ描ける行数、buf: 送っていない行（iolist）、k: buf の行数
  defp push_rows(spi, _rows, 0, buf, _k), do: flush(spi, buf)
  defp push_rows(spi, [], _left, buf, _k), do: flush(spi, buf)
  defp push_rows(spi, [{_row, 0} | rest], left, buf, k), do: push_rows(spi, rest, left, buf, k)

  defp push_rows(spi, [{row, n} | rest], left, buf, k) do
    take = min(min(n, @rows_per_write - k), left)
    buf = [buf, :binary.copy(row, take)]
    rows = [{row, n - take} | rest]

    if k + take == @rows_per_write do
      flush(spi, buf)
      push_rows(spi, rows, left - take, [], 0)
    else
      push_rows(spi, rows, left - take, buf, k + take)
    end
  end

  defp flush(_spi, []), do: :ok
  defp flush(spi, buf), do: write(spi, :erlang.iolist_to_binary(buf))

  defp set_window(spi, x0, y0, x1, y1) do
    # 列アドレス
    cmd(spi, 0x2A, <<x0::16, x1::16>>)
    # 行アドレス
    cmd(spi, 0x2B, <<y0::16, y1::16>>)
    # メモリ書き込み開始
    cmd(spi, 0x2C)
  end

  defp send_pixels(spi, count, color) do
    full = :binary.copy(<<color::16>>, min(count, @chunk_pixels))
    :gpio.digital_write(@dc, :high)
    send_chunks(spi, count, full)
  end

  defp send_chunks(_spi, 0, _full), do: :ok

  defp send_chunks(spi, count, full) when count >= @chunk_pixels do
    write(spi, full)
    send_chunks(spi, count - @chunk_pixels, full)
  end

  defp send_chunks(spi, count, full) do
    write(spi, binary_part(full, 0, count * 2))
  end

  # コマンドを送り、続けてパラメータ（データ）を送る
  defp cmd(spi, command, data \\ <<>>) do
    :gpio.digital_write(@dc, :low)
    write(spi, <<command>>)

    if data != <<>> do
      :gpio.digital_write(@dc, :high)
      write(spi, data)
    end

    :ok
  end

  defp write(spi, data) do
    :ok = :spi.write(spi, :lcd, %{write_data: data})
  end
end
