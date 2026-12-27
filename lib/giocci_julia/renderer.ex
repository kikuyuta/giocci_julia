defmodule GiocciJulia.Renderer do
  @moduledoc """
  段階描画。粗いブロック（16 画素）から細かく（1 画素）描く。

  各段階 `b` では、間隔 `b` の点を計算し、1 点を b x b のブロックとして描く。
  計算（`GiocciJulia.Calc`）は、横に `b` 画素ずつ繰り返した画素の行を返すので、
  ここではその各行を縦に `b` 行ぶん描く。

  1 回の依頼は、計算する場所に依らず `@rows_per_request` 行。同じ大きさにそろえる
  ことで、LCD に送る回数も同じになり、計算を任せた効果だけを比べられる。5 行
  （3200 バイト）なのは、ESP32 が Zenoh で 1 回に受け取れる約 3.9 KB に収めるため。

  計算が `{:error, reason}` を返したら、描くのをやめてそのまま返す。

  ctx:

      %{
        where: :local | :engine,          # 計時の行に出す
        compute: fn req -> ... end,       # req を計算する（GiocciJulia.Compute.run/2）
        draw: fn y, rows -> ... end       # rows（{1 行ぶんの画素, 繰り返す行数} のリスト）を y から描く
      }

  段階ごとに計時の行（`M,` で始まる）をシリアルに出す。

    * `reqs`: 依頼の回数
    * `calc_ms`: 依頼してから結果が届くまで（Engine なら通信を含む）
    * `worker_ms`: `GiocciJulia.Calc` 自身が測った、計算と色付けの時間
    * `lcd_ms`: LCD に送る時間
    * `stage_ms`、`total_ms`: 段階の時間と、描き始めてからの時間
  """

  alias GiocciJulia.View

  @stages [16, 8, 4, 2, 1]
  @width 320
  @height 240
  @row_bytes @width * 2
  @rows_per_request 5

  @doc "`view` を描く。`frame` は何回目の描画か（計時の行に出す）。最後まで描けたら `:done`。"
  def render(view, ctx, frame), do: stages(@stages, view, ctx, frame, now())

  defp stages([], _view, _ctx, _frame, _t0), do: :done

  defp stages([b | rest], view, ctx, frame, t0) do
    ts = now()

    case requests(view, ctx, b, 0, %{calc: 0, worker: 0, lcd: 0, reqs: 0}) do
      {:done, sum} ->
        IO.puts(
          "M,frame=#{frame},where=#{ctx.where},stage=#{b},reqs=#{sum.reqs}," <>
            "calc_ms=#{div(sum.calc, 1000)},worker_ms=#{div(sum.worker, 1000)}," <>
            "lcd_ms=#{div(sum.lcd, 1000)},stage_ms=#{div(now() - ts, 1000)}," <>
            "total_ms=#{div(now() - t0, 1000)}"
        )

        stages(rest, view, ctx, frame, t0)

      error ->
        error
    end
  end

  # y: 次に描く画素の行
  defp requests(_view, _ctx, _b, y, sum) when y >= @height, do: {:done, sum}

  defp requests(view, ctx, b, y, sum) do
    rows = min(@rows_per_request, div(@height - y, b))
    t0 = now()

    case ctx.compute.(View.req(view, y, b, rows)) do
      {:error, _reason} = error ->
        error

      {bin, worker_us} ->
        t1 = now()
        ctx.draw.(y, split_rows(bin, b, rows - 1, []))
        t2 = now()

        sum = %{
          calc: sum.calc + t1 - t0,
          worker: sum.worker + worker_us,
          lcd: sum.lcd + t2 - t1,
          reqs: sum.reqs + 1
        }

        requests(view, ctx, b, y + rows * b, sum)
    end
  end

  # 結果を 1 行ずつに分け、それぞれ b 行ぶん描く形（上から順のリスト）にする
  defp split_rows(_bin, _b, k, acc) when k < 0, do: acc

  defp split_rows(bin, b, k, acc) do
    row = binary_part(bin, k * @row_bytes, @row_bytes)
    split_rows(bin, b, k - 1, [{row, b} | acc])
  end

  defp now, do: :erlang.monotonic_time(:microsecond)
end
