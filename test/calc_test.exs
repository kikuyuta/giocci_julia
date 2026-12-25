defmodule GiocciJulia.CalcTest do
  use ExUnit.Case, async: false

  alias GiocciJulia.{Calc, View}

  defp fx(v), do: Calc.to_fixed(v)

  describe "escape/5" do
    test "原点と -1 は、c がマンデルブロ集合の内側なら脱出しない" do
      assert Calc.escape(0, 0, 0, 0, 100) == 100
      assert Calc.escape(0, 0, fx(-1.0), 0, 100) == 100
    end

    test "遠い点はすぐ脱出する" do
      assert Calc.escape(fx(2.0), fx(2.0), 0, 0, 100) == 0
      assert Calc.escape(0, 0, fx(2.0), fx(2.0), 100) == 1
      assert Calc.escape(0, 0, fx(1.0), fx(1.0), 100) == 2
    end
  end

  describe "grid/1" do
    test "原点について点対称" do
      # 81 x 61 点。中央の点が原点になるように左上を決める
      d = fx(3.2 / 80)
      view = %{View.julia() | origin: {-40 * d, 30 * d}, step: d}
      bin = Calc.grid(Map.merge(view, %{y: 0, stride: 1, nx: 81, ny: 61}))

      assert byte_size(bin) == 81 * 61
      assert :binary.bin_to_list(bin) == Enum.reverse(:binary.bin_to_list(bin))
    end

    test "stride と y で一部の点だけを取り出せる" do
      full = Calc.grid(View.req(View.julia(), 0, 1, 240))
      part = Calc.grid(View.req(View.julia(), 100, 4, 3))

      expected =
        for y <- [100, 104, 108], x <- 0..319//4, into: <<>> do
          <<:binary.at(full, y * 320 + x)>>
        end

      assert part == expected
    end
  end

  describe "色付け" do
    test "0..max の色があり、max（脱出しない点）だけが黒" do
      p = Calc.palette(64)
      assert tuple_size(p) == 65
      assert elem(p, 64) == 0
      for n <- 0..63, do: assert(elem(p, n) != 0)
    end

    test "pixels は grid の各点を、その反復回数の色で stride 画素ぶん並べる" do
      for b <- [1, 4, 16] do
        req = View.req(View.julia(), 96, b, 2)
        blocks = Calc.blocks(Calc.palette(64), b)
        px = Calc.pixels(req)
        assert byte_size(px) == 2 * 640
        assert px == for(<<n <- Calc.grid(req)>>, into: <<>>, do: elem(blocks, n))
      end
    end
  end

  test "compute/1 は画素と時間を返し、GenServer としても呼べる" do
    start_supervised!(Calc)
    req = View.req(View.julia(), 100, 2, 3)
    assert {px, us} = Calc.compute(req)
    assert px == Calc.pixels(req)
    assert is_integer(us) and us >= 0
    assert {^px, _us} = GenServer.call(Calc, {:compute, req})
  end

  test "View: 画面の中央が原点" do
    assert View.point(View.julia(), 160, 120) == {0, 0}
    assert View.describe(View.julia()) == "julia c=(-800e-3, 156e-3)"
  end
end
