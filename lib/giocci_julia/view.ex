defmodule GiocciJulia.View do
  @moduledoc """
  表示範囲。画面の画素と複素平面の対応を決め、`GiocciJulia.Calc` への依頼を作る。

  view は `GiocciJulia.Calc` の依頼（req）のうち、画面全体で共通の部分:

      %{c: {cr, ci}, origin: {re0, im0}, step: d, max_iter: n}

  値は `max_iter` のほかは Q12（`GiocciJulia.Calc.one/0` が 1.0）。
  """

  alias GiocciJulia.Calc

  @width 320
  @height 240
  @max_iter 64

  @doc "このアプリで描く図。c = -0.8 + 0.156i。"
  def julia, do: julia({Calc.to_fixed(-0.8), Calc.to_fixed(0.156)})

  @doc "c を指定したジュリア集合（横幅 3.2、原点が画面の中央）。"
  def julia({cr, ci}) do
    d = Calc.to_fixed(3.2 / @width)

    %{
      c: {cr, ci},
      origin: {-div(@width, 2) * d, div(@height, 2) * d},
      step: d,
      max_iter: @max_iter
    }
  end

  @doc "画素 (x, y) の複素平面での座標（Q12）。"
  def point(view, x, y) do
    %{origin: {re0, im0}, step: d} = view
    {re0 + x * d, im0 - y * d}
  end

  @doc """
  1 回の依頼。間隔 `stride` の点を、画素の行 `py` から `ny` 行ぶん、画面の幅
  いっぱいに取る。
  """
  def req(view, py, stride, ny) do
    Map.merge(view, %{y: py, stride: stride, nx: div(@width, stride), ny: ny})
  end

  @doc "表示用の短い説明（シリアルに出す）。"
  def describe(%{c: {cr, ci}}), do: "julia c=(#{milli(cr)}e-3, #{milli(ci)}e-3)"

  defp milli(v), do: round(v * 1000 / Calc.one())
end
