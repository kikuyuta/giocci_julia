defmodule GiocciJulia.Touch do
  @moduledoc """
  CoreS3 のタッチパネル（FT6336U, I2C 0x38）。

  レジスタ 0x02 から 5 バイト読むと、1 点目のタッチが分かる。

    * 0x02 TD_STATUS: 下位 4 ビットがタッチ点の数
    * 0x03 P1_XH: 下位 4 ビットが X の上位
    * 0x04 P1_XL
    * 0x05 P1_YH: 下位 4 ビットが Y の上位
    * 0x06 P1_YL

  座標は LCD の画素座標（x 0..319, y 0..239）と一致する。

  `start_watcher/2` は、タッチを `@poll_ms` ごとに読み、指を離したときに
  `{:tap, {x, y}}` を送るプロセスを起動する。座標は触れた瞬間の位置。描画で
  忙しいときでも、短いタップを取りこぼさない。
  """

  @compile {:no_warn_undefined, [:i2c]}

  import Bitwise

  @addr 0x38
  @poll_ms 20

  @doc "触れていれば `{:ok, {x, y}}`、触れていなければ `:none` を返す。"
  def read(i2c) do
    case :i2c.read_bytes(i2c, @addr, 0x02, 5) do
      {:ok, <<status, xh, xl, yh, yl>>} when (status &&& 0x0F) in 1..2 ->
        {:ok, {(xh &&& 0x0F) <<< 8 ||| xl, (yh &&& 0x0F) <<< 8 ||| yl}}

      {:ok, _} ->
        :none

      error ->
        error
    end
  end

  @doc "タッチを見張り、タップを `owner` に送るプロセスを起動する。"
  def start_watcher(i2c, owner) do
    spawn_link(fn -> watch(i2c, owner, :up) end)
  end

  defp watch(i2c, owner, state) do
    touch =
      case read(i2c) do
        {:ok, xy} -> xy
        _ -> nil
      end

    {event, state} = step(state, touch)
    if event != nil, do: send(owner, event)
    :timer.sleep(@poll_ms)
    watch(i2c, owner, state)
  end

  @doc """
  1 回の読み取り（触れていれば `{x, y}`、いなければ nil）で状態を進め、
  `{送るもの（なければ nil）, 新しい状態}` を返す。状態は `:up` か `{:down, 座標}`。
  """
  def step(:up, nil), do: {nil, :up}
  def step(:up, xy), do: {nil, {:down, xy}}
  def step({:down, xy}, nil), do: {{:tap, xy}, :up}
  def step({:down, _xy} = state, _touch), do: {nil, state}
end
