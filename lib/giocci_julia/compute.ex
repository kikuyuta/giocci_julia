defmodule GiocciJulia.Compute do
  @moduledoc """
  計算の呼び出し口。同じ関数 `GiocciJulia.Calc.compute/1` を、CoreS3 で実行するか
  Giocci の Engine で実行するかを選ぶ。

  どちらも、結果が出るまで待って `{画素の行のバイナリ, 計算にかかった時間（µs）}` を
  返す。Engine での計算が失敗したら `{:error, reason}`。
  """

  alias GiocciJulia.{Calc, Net}

  @timeout 5_000

  @doc "`req` を `:local`（CoreS3）か `:engine`（Giocci の Engine）で計算する。"
  def run(:local, req), do: Calc.compute(req)

  # `Calc` は、`GiocciJulia.Net` が `GiocciPico.save_module/2` で Engine に送っておく
  def run(:engine, req) do
    mfa = {Calc, :compute, [req]}

    case GiocciPico.exec_func(Net.relay(), mfa, timeout: @timeout) do
      {bin, us} = result when is_binary(bin) and is_integer(us) -> result
      {:error, _} = error -> error
      other -> {:error, {:unexpected, other}}
    end
  catch
    :exit, reason -> {:error, {:exit, reason}}
  end
end
