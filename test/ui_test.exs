defmodule GiocciJulia.UITest do
  use ExUnit.Case, async: true

  alias GiocciJulia.UI

  test "LOCAL と ENGINE を交互に描く。Engine の準備ができていなければ LOCAL で描く" do
    assert UI.next_where(:local, true) == :engine
    assert UI.next_where(:engine, true) == :local
    assert UI.next_where(:local, false) == :local
    assert UI.next_where(:engine, false) == :local
  end

  test "結果の比較（計算時間の違いは見ない）" do
    assert UI.compare({<<1, 2>>, 10}, {<<1, 2>>, 3}) == "local == engine (2 bytes)"
    assert UI.compare({<<1, 2>>, 10}, {<<1, 3>>, 10}) =~ "local != engine"
    assert UI.compare({<<1, 2>>, 10}, {:error, :timeout}) == "engine error :timeout"
  end
end
