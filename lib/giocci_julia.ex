defmodule GiocciJulia do
  @moduledoc """
  ジュリア集合を M5Stack CoreS3 に描き、計算を CoreS3（AtomVM）でした場合と
  Giocci の Engine（BEAM）に任せた場合を、タップで切り替えて比べるアプリ。
  """

  alias GiocciJulia.{Board, CalcSup, Lcd, Net, UI}

  @doc "入口。AtomVM が起動時に呼ぶ。戻らない。"
  def start do
    IO.puts("giocci_julia: start")

    # 電源と LCD
    i2c = Board.open_i2c()
    :ok = Board.init(i2c)
    lcd = Lcd.open()
    Lcd.fill(lcd, 0)

    # CoreS3 で計算するワーカー
    {:ok, _pid} = CalcSup.start_link()

    # Wi-Fi と Giocci への接続（別プロセス。待たずに描き始める）
    Net.start(self())

    UI.run(i2c, lcd)
  end
end
