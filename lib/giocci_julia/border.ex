defmodule GiocciJulia.Border do
  @moduledoc """
  画面のいちばん外側の枠（幅 `@width_px` 画素）。描画中と描き終わりで色を変え、
  今どちらなのかを画面で分かるようにする。

  描画の帯は幅いっぱいなので、そのままだと枠を上書きしてしまう。そこで、
  LCD に送る前の行に `frame_rows/3` で枠を入れる（行の左右の端と、画面の上下の
  `@width_px` 行を枠の色にする）。送ったあとに枠を描き直すより SPI の手間が少ない。
  """

  alias GiocciJulia.Lcd

  @width_px 6
  @screen_w 320
  @screen_h 240

  @doc "描画中の枠の色（オレンジ）。"
  def drawing, do: 0xFD20

  @doc "描き終わったときの枠の色（白）。"
  def done, do: 0xFFFF

  @doc "枠の太さ（画素）。"
  def width_px, do: @width_px

  @doc "枠だけを `color` で描く。"
  def draw(lcd, color) do
    Lcd.fill_rect(lcd, 0, 0, @screen_w, @width_px, color)
    Lcd.fill_rect(lcd, 0, @screen_h - @width_px, @screen_w, @width_px, color)
    Lcd.fill_rect(lcd, 0, 0, @width_px, @screen_h, color)
    Lcd.fill_rect(lcd, @screen_w - @width_px, 0, @width_px, @screen_h, color)
  end

  @doc """
  `y` から描く行のリスト（`{1 行ぶんの画素, 繰り返す行数}`、`GiocciJulia.Lcd.draw_rows/3`
  の形）に枠を入れる。上下の枠に入る行は全部枠の色にし、ほかの行は左右の端を
  枠の色にする。
  """
  def frame_rows(y, rows, color) do
    side = :binary.copy(<<color::16>>, @width_px)
    full = :binary.copy(<<color::16>>, @screen_w)
    frame_rows(y, rows, side, full, [])
  end

  defp frame_rows(_y, [], _side, _full, acc), do: Enum.reverse(acc)

  defp frame_rows(y, [{row, n} | rest], side, full, acc) do
    y_end = y + n
    # 上の枠に入る行数、下の枠に入る行数、残りが真ん中
    top = max(0, min(y_end, @width_px) - y)
    bottom = max(0, y_end - max(y, @screen_h - @width_px))
    middle = n - top - bottom

    acc = if top > 0, do: [{full, top} | acc], else: acc
    acc = if middle > 0, do: [{sides(row, side), middle} | acc], else: acc
    acc = if bottom > 0, do: [{full, bottom} | acc], else: acc
    frame_rows(y_end, rest, side, full, acc)
  end

  defp sides(row, side) do
    inner = byte_size(row) - 4 * @width_px
    <<side::binary, binary_part(row, 2 * @width_px, inner)::binary, side::binary>>
  end
end
