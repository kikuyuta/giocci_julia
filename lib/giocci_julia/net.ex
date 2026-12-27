defmodule GiocciJulia.Net do
  @moduledoc """
  Wi-Fi に接続し、GiocciPico（Giocci の AtomVM 用 Client）を起動して、
  計算のモジュール `GiocciJulia.Calc` を Engine に送る。

  接続は別プロセスで行うので、描画（`GiocciJulia.UI`）は待たされない。
  CoreS3 だけで描き始め、準備ができたら `owner` に `{:net, :ready}` を送る。
  途中の様子は `{:net, {:log, text}}` で送る（spawn したプロセスからの
  `IO.puts` はシリアルに出ないことがあるので、`owner` に出してもらう）。

  Engine での計算に失敗した `owner` から `:reconnect` が届いたら、登録とモジュールの
  送信をやり直し、できたらまた `{:net, :ready}` を送る。

    * Wi-Fi の SSID とパスワードは AtomVM の NVS から読む
    * 接続先の zenohd は、コンパイル時の環境変数 `ZENOHD_CONNECT_ENDPOINT`
      （例: `tcp/<host>:7447`）で決める。無ければ CoreS3 だけで動く
    * Relay の名前は `@relay`（GiocciRelay の既定の名前）
  """

  @compile {:no_warn_undefined, [:esp, :network]}

  @endpoint (case System.get_env("ZENOHD_CONNECT_ENDPOINT") do
               v when v in [nil, ""] -> nil
               v -> v
             end)

  @relay "giocci_relay"
  @client "giocci_julia"

  # Wi-Fi が切れたときに、つなぎ直すまでの時間
  @wifi_retry_ms 2_000
  # Giocci につながらなかったときに、やり直すまでの時間
  @retry_ms 3_000

  @doc "Relay の名前。"
  def relay, do: @relay

  @doc "コンパイル時に埋め込んだ zenohd の接続先（無ければ nil）。"
  def endpoint, do: @endpoint

  @doc "接続を別プロセスで始め、その pid をすぐに返す。"
  def start(owner) do
    spawn(fn -> run(owner) end)
  end

  defp run(owner) do
    if @endpoint == nil do
      log(owner, "ZENOHD_CONNECT_ENDPOINT was not set at compile time, offload disabled")
    else
      # GiocciPico の起動に失敗したときに、このプロセスごと落ちないようにする
      Process.flag(:trap_exit, true)

      case connect_wifi(owner) do
        :ok ->
          giocci_loop(owner, 1)

        error ->
          log(owner, "WiFi: cannot start (#{inspect(error)}), offload disabled")
      end
    end

    # :network.start_link と GiocciPico でリンクしているので、終わらせない
    idle(owner)
  end

  defp idle(owner) do
    receive do
      :reconnect -> giocci_loop(owner, 1)
      _ -> :ok
    end

    idle(owner)
  end

  defp giocci_loop(owner, try_no) do
    log(owner, "Giocci: connecting to #{@endpoint} (try #{try_no})")

    case setup_giocci() do
      :ok ->
        log(owner, "Giocci: ready (relay #{@relay})")
        send(owner, {:net, :ready})

      error ->
        log(owner, "Giocci: #{inspect(error)}, retry in #{div(@retry_ms, 1000)} s")
        :timer.sleep(@retry_ms)
        giocci_loop(owner, try_no + 1)
    end
  end

  defp setup_giocci do
    with :ok <- ensure_started(),
         :ok <- GiocciPico.register_client(@relay),
         :ok <- check_saved(GiocciPico.save_module(@relay, GiocciJulia.Calc)) do
      :ok
    end
  end

  defp ensure_started do
    case Process.whereis(GiocciPico.Supervisor) do
      nil ->
        {:ok, config} = ZenohexPico.Config.default()
        {:ok, config} = ZenohexPico.Config.insert(config, :connect, @endpoint)

        case GiocciPico.start_link(zenohex_pico_config: config, client_name: @client) do
          {:ok, _pid} -> :ok
          error -> error
        end

      _pid ->
        :ok
    end
  end

  # save_module は Engine ごとの結果のリスト（`:ok` か `{:error, _}`）を返す
  defp check_saved(results) when is_list(results) do
    case Enum.filter(results, fn r -> r != :ok end) do
      [] when results != [] -> :ok
      [] -> {:error, :no_engine}
      errors -> {:error, {:save_module, errors}}
    end
  end

  defp check_saved(other), do: other

  defp connect_wifi(owner) do
    with {:ok, ssid} <- :esp.nvs_fetch_binary(:atomvm, :sta_ssid),
         {:ok, psk} <- :esp.nvs_fetch_binary(:atomvm, :sta_psk) do
      me = self()

      {:ok, _} =
        :network.start_link(
          sta: [
            ssid: ssid,
            psk: psk,
            got_ip: fn info -> send(me, {:got_ip, info}) end,
            disconnected: fn -> on_wifi_disconnected(owner) end
          ]
        )

      log(owner, "WiFi: connecting")
      wait_ip(owner)
    end
  end

  # network ドライバは切れても自分ではつなぎ直さないので、少し待ってつなぎ直す。
  # コールバックの中から network を呼ぶと詰まるかもしれないので、別プロセスで行う
  defp on_wifi_disconnected(owner) do
    log(owner, "WiFi: disconnected, reconnecting in #{div(@wifi_retry_ms, 1000)} s")

    spawn(fn ->
      :timer.sleep(@wifi_retry_ms)
      :network.sta_connect()
    end)
  end

  defp wait_ip(owner) do
    receive do
      {:got_ip, {{a, b, c, d}, _mask, _gw}} ->
        log(owner, "WiFi: got IP #{a}.#{b}.#{c}.#{d}")
        :ok

      {:got_ip, info} ->
        log(owner, "WiFi: got IP #{inspect(info)}")
        :ok
    end
  end

  defp log(owner, text), do: send(owner, {:net, {:log, text}})
end
