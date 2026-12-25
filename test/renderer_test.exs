defmodule GiocciJulia.RendererTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias GiocciJulia.{Calc, CalcSup, Compute, Renderer, View}

  defmodule Failing do
    @behaviour GiocciJulia.Compute
    @impl true
    def compute(_req), do: {:error, :boom}
    @impl true
    def cancel, do: :ok
  end

  # 結果がいつまでも出ない計算
  defmodule Stuck do
    @behaviour GiocciJulia.Compute
    @impl true
    def compute(_req), do: :timer.sleep(:infinity)
    @impl true
    def cancel, do: :ok
  end

  setup do
    start_supervised!(%{id: CalcSup, start: {CalcSup, :start_link, []}, type: :supervisor})
    :ok
  end

  defp ctx(compute, handle \\ fn _msg -> :none end) do
    me = self()

    %{
      where: :local,
      compute: compute,
      draw: fn y, rows -> send(me, {:draw, y, rows}) end,
      handle: fn
        # テスト用の記録は、描画中のメッセージとして扱わずに取り分ける
        {:draw, _, _} = msg ->
          :erlang.put(:drawn, [msg | :erlang.get(:drawn)])
          :none

        msg ->
          handle.(msg)
      end
    }
  end

  defp render(ctx) do
    :erlang.put(:drawn, [])
    out = capture_io(fn -> send(self(), {:result, Renderer.render(View.julia(), ctx, 7)}) end)
    assert_received {:result, result}
    {result, Enum.reverse(:erlang.get(:drawn)) ++ rest(), out}
  end

  defp rest do
    receive do
      {:draw, _, _} = msg -> [msg | rest()]
    after
      0 -> []
    end
  end

  test "各段階で、画面の全部の行を上から順にちょうど 1 回ずつ描く" do
    {result, drawn, out} = render(ctx(Compute.Local))
    assert result == :done

    # 5 行ずつ: 3 + 6 + 12 + 24 + 48 回
    assert length(drawn) == 93

    rows =
      for {:draw, y, rows} <- drawn,
          {{row, n}, k} <- Enum.with_index(rows),
          do: {y + k * n, n, row}

    expected = for b <- [16, 8, 4, 2, 1], y <- 0..239//b, do: {y, b}
    assert Enum.map(rows, fn {y, n, _} -> {y, n} end) == expected

    # 最後の段階は、画面全体を一度に計算したものと同じ
    last = for {_y, 1, row} <- rows, into: <<>>, do: row
    assert last == Calc.pixels(View.req(View.julia(), 0, 1, 240))

    lines = for "M," <> _ = line <- String.split(out, "\n"), do: line
    assert length(lines) == 5

    assert List.last(lines) =~
             ~r/^M,frame=7,where=local,stage=1,reqs=48,calc_ms=\d+,worker_ms=\d+,lcd_ms=\d+,stage_ms=\d+,total_ms=\d+$/
  end

  test "計算が失敗したら、描画をやめて :compute_error を返す" do
    assert {{:interrupted, {:compute_error, :boom}}, [], _} = render(ctx(Failing))
  end

  test "結果を待っている間でも、メッセージで描画をやめられる" do
    send(self(), :ignored)
    send(self(), {:tap, {1, 2}})

    handle = fn
      :ignored -> :none
      {:tap, xy} -> {:switch, xy}
    end

    assert {{:interrupted, {:switch, {1, 2}}}, [], _} = render(ctx(Stuck, handle))
  end

  test "LOCAL の計算をやめるとワーカーが入れ替わり、続けて何度やめても使える" do
    # 最後まで計算すると長くかかる依頼
    long = %{View.req(View.julia({0, 0}), 0, 1, 1) | step: 0, origin: {0, 0}, ny: 10_000_000}

    for _ <- 1..10 do
      before = Process.whereis(Calc)
      job = Compute.start(Compute.Local, long)
      Process.sleep(5)
      assert Compute.cancel(Compute.Local, job) == :ok
      assert Process.whereis(Calc) != before
    end

    refute_received {:computed, _, _}
    assert {px, _us} = Compute.Local.compute(View.req(View.julia(), 0, 16, 1))
    assert byte_size(px) == 640
  end
end
