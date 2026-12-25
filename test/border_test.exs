defmodule BorderTest do
  use ExUnit.Case, async: true

  alias GiocciJulia.Border

  @c 0xABCD
  @w Border.width_px()
  # 1 行ぶん（320 画素）。画素の値はその x
  @row for x <- 0..319, into: <<>>, do: <<x::16>>

  defp expand(rows), do: Enum.flat_map(rows, fn {row, n} -> List.duplicate(row, n) end)
  defp px(row, x), do: :binary.part(row, x * 2, 2)

  test "真ん中の行は左右の端だけ枠の色になる" do
    [{row, 5}] = Border.frame_rows(100, [{@row, 5}], @c)
    assert byte_size(row) == 640

    for x <- 0..(@w - 1), do: assert(px(row, x) == <<@c::16>>)
    for x <- (320 - @w)..319, do: assert(px(row, x) == <<@c::16>>)
    assert px(row, @w) == <<@w::16>>
    assert px(row, 319 - @w) == <<319 - @w::16>>
  end

  test "上下の枠に入る行は全部枠の色になり、行数は変わらない" do
    full = :binary.copy(<<@c::16>>, 320)

    # 段階 16 の最初の帯（0..15 行）と最後の帯（224..239 行）
    top = expand(Border.frame_rows(0, [{@row, 16}], @c))
    assert length(top) == 16
    assert Enum.take(top, @w) == List.duplicate(full, @w)
    assert Enum.at(top, @w) != full

    bottom = expand(Border.frame_rows(224, [{@row, 16}], @c))
    assert length(bottom) == 16
    assert Enum.take(bottom, -@w) == List.duplicate(full, @w)
    assert Enum.at(bottom, 15 - @w) != full
  end

  test "1 行ずつの帯が続いても、y を正しく進める" do
    rows = expand(Border.frame_rows(0, List.duplicate({@row, 1}, 240), @c))
    full = :binary.copy(<<@c::16>>, 320)
    assert length(rows) == 240
    assert Enum.count(rows, &(&1 == full)) == 2 * @w
  end
end
