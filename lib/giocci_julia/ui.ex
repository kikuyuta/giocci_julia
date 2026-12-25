defmodule GiocciJulia.UI do
  @moduledoc """
  画面と操作。ジュリア集合を描き、タップするたびに計算する場所を
  LOCAL（CoreS3）と ENGINE（Giocci の Engine）で入れ替えて、最初から描き直す。

    * いちばん外側の枠: 描画中はオレンジ、描き終わると白（`GiocciJulia.Border`）
    * 左上の四角: 計算する場所（緑 = LOCAL、紫 = ENGINE）
    * 切り替えを受け付けると、タップした場所に白い小さな四角を描く

  Engine の準備（`GiocciJulia.Net`）ができる前のタップでは切り替えない。Engine での
  計算が失敗したら、LOCAL に戻して描き直す。

  タッチ（`GiocciJulia.Touch`）とネットワーク（`GiocciJulia.Net`）は別のプロセスで
  動き、`{:tap, {x, y}}` と `{:net, msg}` をこのプロセスに送ってくる。

  AtomVM では、spawn したプロセスからの `IO.puts` がシリアルに出ないことがある
  ので、このループは `GiocciJulia.start/0` を呼んだプロセスで回す。
  """

  alias GiocciJulia.{Border, Calc, Compute, Lcd, Renderer, Touch, View}

  @color_local 0x07E0
  @color_engine 0xF81F
  @color_tap 0xFFFF

  # 左上の四角（枠の内側に置く）
  @marker_xy 9
  @marker_size 12

  def run(i2c, lcd) do
    Touch.start_watcher(i2c, self())

    # Engine の準備ができたか。描画中に届くメッセージの処理の中で書き換えるので
    # プロセス辞書に置く
    :erlang.put(:engine_ready, false)
    loop(lcd, :local, 1)
  end

  # 1 回の描画。frame は何回目の描画か
  defp loop(lcd, where, frame) do
    view = View.julia()
    IO.puts("frame #{frame}: #{where} #{View.describe(view)}")
    Border.draw(lcd, Border.drawing())
    where_marker(lcd, where)

    event =
      case Renderer.render(view, ctx(lcd, where), frame) do
        :done ->
          IO.puts("frame #{frame}: done, tap to switch")
          Border.draw(lcd, Border.done())
          wait_event(where)

        {:interrupted, event} ->
          IO.puts("frame #{frame}: interrupted")
          event
      end

    case event do
      {:switch, to, {x, y}} ->
        IO.puts("tap (#{x}, #{y}): switch to #{to}")
        Lcd.fill_rect(lcd, x - 3, y - 3, 7, 7, @color_tap)
        loop(lcd, to, frame + 1)

      {:compute_error, reason} ->
        IO.puts("compute error on #{where}: #{inspect(reason)}, back to local")
        loop(lcd, :local, frame + 1)
    end
  end

  defp ctx(lcd, where) do
    %{
      where: where,
      compute: if(where == :local, do: Compute.Local, else: Compute.Engine),
      draw: fn y, rows ->
        Lcd.draw_rows(lcd, y, Border.frame_rows(y, rows, Border.drawing()))
        # 左上の四角を上書きしたら描き直す
        if y < @marker_xy + @marker_size, do: where_marker(lcd, where)
      end,
      handle: fn msg -> handle(where, msg) end
    }
  end

  # 描き終わったあと、次の操作を待つ
  defp wait_event(where) do
    receive do
      msg ->
        case handle(where, msg) do
          :none -> wait_event(where)
          event -> event
        end
    end
  end

  # 届いたメッセージを処理する。描き直すときはその出来事を、そうでなければ :none を返す
  defp handle(where, msg) do
    case msg do
      {:tap, xy} ->
        case next_where(where, :erlang.get(:engine_ready)) do
          :not_ready ->
            IO.puts("tap: engine is not ready yet")
            :none

          to ->
            {:switch, to, xy}
        end

      {:net, :ready} ->
        :erlang.put(:engine_ready, true)
        IO.puts("engine ready: tap to switch")
        start_verify()
        :none

      {:net, {:log, text}} ->
        IO.puts(text)
        :none

      {:verify, text} ->
        IO.puts("verify: #{text}")
        :none

      # やめた計算の結果が入れ違いで届いた
      {:computed, _ref, _result} ->
        :none

      other ->
        IO.puts("ui: unexpected #{inspect(other)}")
        :none
    end
  end

  @doc "タップしたときに、次に計算する場所。Engine の準備ができていなければ `:not_ready`。"
  def next_where(:engine, _ready), do: :local
  def next_where(:local, true), do: :engine
  def next_where(:local, _ready), do: :not_ready

  # 計算する場所のしるし（左上の四角）
  defp where_marker(lcd, where) do
    color = if where == :local, do: @color_local, else: @color_engine
    Lcd.fill_rect(lcd, @marker_xy, @marker_xy, @marker_size, @marker_size, color)
  end

  # 同じ依頼を CoreS3 と Engine で計算し、結果が一致するかを調べる（画面の中ほどの
  # 2 行、640 点）。描画とタップを待たせないように別のプロセスで行い、結果は
  # `{:verify, text}` で受け取る
  defp start_verify do
    me = self()

    spawn(fn ->
      view = View.julia()
      req = View.req(view, 100, 1, 2)
      {local, _us} = Calc.compute(req)

      result =
        case Compute.Engine.compute(req) do
          {:error, reason} -> "engine error #{inspect(reason)}"
          {engine, _us} -> compare(local, engine)
        end

      send(me, {:verify, "#{View.describe(view)} rows 100-101: #{result}"})
    end)
  end

  @doc "2 つの結果を比べた説明。"
  def compare(same, same), do: "local == engine (#{byte_size(same)} bytes)"

  def compare(local, engine) do
    "local != engine (local #{byte_size(local)}, engine #{byte_size(engine)} bytes)"
  end
end
