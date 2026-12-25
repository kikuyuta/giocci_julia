defmodule GiocciJulia.MixProject do
  use Mix.Project

  def project do
    [
      app: :giocci_julia,
      version: "0.1.0",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      atomvm: [start: GiocciJulia],
      aliases: [
        flash: [
          # 接続先の zenohd（環境変数 ZENOHD_CONNECT_ENDPOINT）はコンパイル時に
          # 埋め込むので、変えたときに反映されるよう毎回コンパイルし直す
          "compile --force",
          "atomvm.packbeam",
          "atomvm.esp32.flash --port #{port()} --baud 921600"
        ]
      ]
    ]
  end

  # zenohex_pico はホスト向けにビルドすると zenoh-pico の C ライブラリを
  # 取ってきて NIF を作ろうとする。AtomVM 向け（avm_esp32）を既定にする。
  # mix test もこのまま動く（ホストの BEAM で、ZenohexPico を使わない部分だけ試す）
  def cli do
    [default_target: :avm_esp32]
  end

  def application do
    [
      extra_applications: [:logger]
    ]
  end

  defp deps do
    [
      # Giocci の AtomVM 用 Client
      {:giocci_pico, "~> 0.7.0-alpha.3"},
      # Zenoh（NIF は AtomVM のファームウェアに入っている）。版は書き込んだ
      # ファームウェアに合わせる。giocci_pico 0.7.0-alpha.3 は alpha.4 を指定して
      # いるので、override で alpha.5 にそろえる
      {:zenohex_pico, "== 0.1.0-alpha.5", override: true},
      # ここから下はビルドにだけ使う。runtime: false にしないと packbeam に入り、
      # main.avm の領域（1MB）に収まらない
      {:exatomvm, git: "https://github.com/atomvm/ExAtomVM/", runtime: false},
      {:atomvm, "~> 0.7.0-beta.0", optional: true, runtime: false},
      # giocci_pico が実行時の依存にしているので、override で外す
      {:pythonx, "~> 0.4.0", runtime: false, override: true}
    ]
  end

  # 書き込むシリアルポート。環境変数 PORT で変えられる
  defp port do
    System.get_env("PORT") ||
      case :os.type() do
        {:unix, :darwin} -> "/dev/cu.usbmodem2101"
        _ -> "/dev/ttyACM0"
      end
  end
end
