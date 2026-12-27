defmodule GiocciJulia.RendererTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  alias GiocciJulia.{Calc, Compute, Renderer, View}

  # 描いた結果、`draw` に渡された `{y, rows}` のリスト、シリアルへの出力を返す
  defp render(compute) do
    me = self()
    ctx = %{where: :local, compute: compute, draw: fn y, rows -> send(me, {:draw, y, rows}) end}
    out = capture_io(fn -> send(me, {:result, Renderer.render(View.julia(), ctx, 7)}) end)
    assert_received {:result, result}
    {result, drawn(), out}
  end

  defp drawn do
    receive do
      {:draw, y, rows} -> [{y, rows} | drawn()]
    after
      0 -> []
    end
  end

  test "各段階で、画面の全部の行を上から順にちょうど 1 回ずつ描く" do
    {result, drawn, out} = render(fn req -> Compute.run(:local, req) end)
    assert result == :done

    # 5 行ずつ: 3 + 6 + 12 + 24 + 48 回
    assert length(drawn) == 93

    rows =
      for {y, rows} <- drawn,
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

  test "計算が失敗したら、描くのをやめてエラーを返す" do
    assert {{:error, :boom}, [], _} = render(fn _req -> {:error, :boom} end)
  end

  test "途中で失敗したら、そこで描くのをやめる" do
    # 2 段階目（8 画素）の 2 回目の依頼で失敗させる
    compute = fn
      %{stride: 8, y: 40} -> {:error, :boom}
      req -> Compute.run(:local, req)
    end

    assert {{:error, :boom}, drawn, out} = render(compute)
    assert length(drawn) == 4
    assert out =~ "stage=16,"
    refute out =~ "stage=8,"
  end
end
