defmodule GiocciJulia.UITest do
  use ExUnit.Case, async: true

  alias GiocciJulia.{Touch, UI}

  test "タップで LOCAL と ENGINE を入れ替える。Engine の準備ができるまでは切り替えない" do
    assert UI.next_where(:local, false) == :not_ready
    assert UI.next_where(:local, true) == :engine
    assert UI.next_where(:engine, true) == :local
  end

  test "結果の比較" do
    assert UI.compare(<<1, 2>>, <<1, 2>>) == "local == engine (2 bytes)"
    assert UI.compare(<<1, 2>>, <<1, 3>>) =~ "local != engine"
  end

  test "触れて離すと、触れた瞬間の位置でタップを 1 回送る" do
    {events, state} =
      Enum.flat_map_reduce([nil, {10, 20}, {11, 21}, nil, nil], :up, fn touch, state ->
        {event, state} = Touch.step(state, touch)
        {List.wrap(event), state}
      end)

    assert events == [{:tap, {10, 20}}]
    assert state == :up
  end
end
