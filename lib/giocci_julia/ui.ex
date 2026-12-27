defmodule GiocciJulia.UI do
  @moduledoc """
  描く順番と画面のしるし。ジュリア集合を、計算する場所を LOCAL（CoreS3）と
  ENGINE（Giocci の Engine）で交互に替えながら、繰り返し描く。

    * いちばん外側の枠: 描画中はオレンジ、描き終わると白（`GiocciJulia.Border`）
    * 左上の四角: 計算する場所（緑 = LOCAL、紫 = ENGINE）

  ENGINE の番に Engine の準備（`GiocciJulia.Net`）ができていなければ、LOCAL で描く。
  Engine での計算が失敗したら、LOCAL で最初から描き直し、`GiocciJulia.Net` に
  つなぎ直してもらう。

  AtomVM では、spawn したプロセスからの `IO.puts` がシリアルに出ないことがある
  ので、このループは `GiocciJulia.start/0` を呼んだプロセスで回し、`Net` のログも
  ここで出す。
  """

  alias GiocciJulia.{Border, Compute, Lcd, Renderer, View}

  @color_local 0x07E0
  @color_engine 0xF81F

  # 左上の四角（枠の内側に置く）
  @marker_xy 9
  @marker_size 12

  # 描き終わった絵を見せておく時間
  @pause_ms 5_000

  def run(lcd, net) do
    # Engine の準備ができたか。描画の合間に届くメッセージで書き換えるので
    # プロセス辞書に置く
    :erlang.put(:engine_ready, false)
    loop(lcd, net, :local, 1)
  end

  # 1 枚描いて次へ。frame は何回目の描画か
  defp loop(lcd, net, where, frame) do
    case draw(lcd, where, frame) do
      :done ->
        IO.puts("frame #{frame}: done")
        Border.draw(lcd, Border.done())
        handle_net(@pause_ms)
        loop(lcd, net, next_where(where, :erlang.get(:engine_ready)), frame + 1)

      {:error, reason} ->
        IO.puts("compute error on #{where}: #{inspect(reason)}, back to local")
        :erlang.put(:engine_ready, false)
        send(net, :reconnect)
        loop(lcd, net, :local, frame + 1)
    end
  end

  @doc "次に計算する場所。LOCAL の次は ENGINE だが、準備ができていなければ LOCAL のまま。"
  def next_where(:local, true), do: :engine
  def next_where(_where, _ready), do: :local

  defp draw(lcd, where, frame) do
    view = View.julia()
    if where == :engine, do: verify_once(view)

    IO.puts("frame #{frame}: #{where} #{View.describe(view)}")
    Border.draw(lcd, Border.drawing())
    where_marker(lcd, where)

    ctx = %{
      where: where,
      compute: fn req -> Compute.run(where, req) end,
      draw: fn y, rows ->
        Lcd.draw_rows(lcd, y, Border.frame_rows(y, rows, Border.drawing()))
        # 左上の四角を上書きしたら描き直す
        if y < @marker_xy + @marker_size, do: where_marker(lcd, where)
        handle_net(0)
      end
    }

    Renderer.render(view, ctx, frame)
  end

  # 計算する場所のしるし（左上の四角）
  defp where_marker(lcd, where) do
    color = if where == :local, do: @color_local, else: @color_engine
    Lcd.fill_rect(lcd, @marker_xy, @marker_xy, @marker_size, @marker_size, color)
  end

  # `ms` のあいだ、`GiocciJulia.Net` からのメッセージを処理する。0 なら届いている分だけ
  defp handle_net(ms), do: handle_net_until(now_ms() + ms)

  defp handle_net_until(deadline) do
    receive do
      {:net, :ready} ->
        :erlang.put(:engine_ready, true)
        IO.puts("engine ready")
        handle_net_until(deadline)

      {:net, {:log, text}} ->
        IO.puts(text)
        handle_net_until(deadline)
    after
      max(0, deadline - now_ms()) -> :ok
    end
  end

  defp now_ms, do: :erlang.monotonic_time(:millisecond)

  # 最初に ENGINE で描く前に 1 回だけ、同じ依頼を両方で計算し、結果が一致するかを
  # 調べる（画面の中ほどの 2 行、640 点）
  defp verify_once(view) do
    if :erlang.put(:verified, true) != true do
      req = View.req(view, 100, 1, 2)
      result = compare(Compute.run(:local, req), Compute.run(:engine, req))
      IO.puts("verify: #{View.describe(view)} rows 100-101: #{result}")
    end
  end

  @doc "LOCAL と ENGINE の計算結果を比べた説明。"
  def compare(_local, {:error, reason}), do: "engine error #{inspect(reason)}"
  def compare({same, _}, {same, _}), do: "local == engine (#{byte_size(same)} bytes)"

  def compare({local, _}, {engine, _}) do
    "local != engine (local #{byte_size(local)}, engine #{byte_size(engine)} bytes)"
  end
end
