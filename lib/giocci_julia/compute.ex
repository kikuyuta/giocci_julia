defmodule GiocciJulia.Compute do
  @moduledoc """
  計算の呼び出し口。実装を差し替えると、計算する場所が変わる。

    * `GiocciJulia.Compute.Local`: CoreS3 の上の `GiocciJulia.Calc`（GenServer）
    * `GiocciJulia.Compute.Engine`: Giocci の Engine

  `start/2` は計算を別のプロセスで始めてすぐ戻る。結果は呼んだプロセスに
  `{:computed, ref, result}` で届く。待っている間もタップなどのメッセージを
  受け取れるようにするため。
  """

  @type result :: {pixels :: binary(), worker_us :: non_neg_integer()} | {:error, term()}

  @doc "`req` を計算し、結果が出るまで待って返す。"
  @callback compute(req :: map()) :: result()

  @doc "途中でやめた計算の後始末をする。"
  @callback cancel() :: :ok

  @doc "`module` での計算を始める。`{ref, pid}` を返す。"
  def start(module, req) do
    me = self()
    ref = make_ref()
    pid = spawn(fn -> send(me, {:computed, ref, module.compute(req)}) end)
    {ref, pid}
  end

  @doc """
  始めた計算をやめる。入れ違いで結果が届くことがあるので、受け取る側は
  知らない ref の `{:computed, _, _}` を捨てること。
  """
  def cancel(module, {_ref, pid}) do
    :erlang.exit(pid, :kill)
    module.cancel()
  end
end

defmodule GiocciJulia.Compute.Local do
  @moduledoc "CoreS3 の上の `GiocciJulia.Calc` で計算する。"

  @behaviour GiocciJulia.Compute

  alias GiocciJulia.{Calc, CalcSup}

  @impl true
  def compute(req) do
    GenServer.call(Calc, {:compute, req}, :infinity)
  catch
    :exit, reason -> {:error, {:exit, reason}}
  end

  # 止めないと、やめた計算が CPU を使い続け、次の依頼も待たされる
  @impl true
  def cancel, do: CalcSup.restart_calc()
end

defmodule GiocciJulia.Compute.Engine do
  @moduledoc """
  Giocci の Engine で計算する。

  `GiocciJulia.Calc` は、起動時に `GiocciJulia.Net` が `GiocciPico.save_module/2` で
  Engine に送っておく。ここでは `GiocciPico.exec_func/3` でその関数を呼ぶ。
  """

  @behaviour GiocciJulia.Compute

  @timeout 5_000

  @impl true
  def compute(req) do
    mfa = {GiocciJulia.Calc, :compute, [req]}

    case GiocciPico.exec_func(GiocciJulia.Net.relay(), mfa, timeout: @timeout) do
      {bin, us} = result when is_binary(bin) and is_integer(us) -> result
      {:error, _} = error -> error
      other -> {:error, {:unexpected, other}}
    end
  catch
    :exit, reason -> {:error, {:exit, reason}}
  end

  # Engine での計算はすぐ終わるので、止めずに結果を捨てるだけでよい
  @impl true
  def cancel, do: :ok
end

defmodule GiocciJulia.CalcSup do
  @moduledoc "CoreS3 で計算するための Supervisor。下に `GiocciJulia.Calc` が 1 つある。"

  alias GiocciJulia.Calc

  def start_link do
    Supervisor.start_link([Calc], strategy: :one_for_one, name: __MODULE__)
  end

  @doc """
  計算の途中でも `GiocciJulia.Calc` を止めて、立ち上げ直す。

  異常終了ではないので、Supervisor の再起動の回数には数えられない（続けて
  タップしても、回数の上限で落ちることはない）。
  """
  def restart_calc do
    :ok = Supervisor.terminate_child(__MODULE__, Calc)
    {:ok, _pid} = Supervisor.restart_child(__MODULE__, Calc)
    :ok
  end
end
