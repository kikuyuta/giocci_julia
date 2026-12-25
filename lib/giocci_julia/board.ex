defmodule GiocciJulia.Board do
  @moduledoc """
  M5Stack CoreS3 の内部 I2C バスと、その上の電源まわりの IC を扱う。

  内部 I2C（SDA=G12, SCL=G11）には次の IC がつながっている。

    * AXP2101 (0x34) 電源管理 IC。LCD バックライト（DLDO1）などの電源を出す
    * AW9523  (0x58) IO エキスパンダ。LCD / タッチのリセット線を持つ
    * FT6336U (0x38) タッチパネル（`GiocciJulia.Touch`）

  レジスタ値は M5Unified / M5GFX の CoreS3 向け初期化に合わせている。
  """

  @compile {:no_warn_undefined, [:i2c]}

  import Bitwise

  @sda 12
  @scl 11

  @axp2101 0x34
  @aw9523 0x58

  @doc "内部 I2C バスを開く。"
  def open_i2c do
    :i2c.open(sda: @sda, scl: @scl, clock_speed_hz: 400_000, peripheral: "i2c0")
  end

  @doc "電源と IO エキスパンダを初期化し、LCD とタッチのリセットを解除する。"
  def init(i2c) do
    # --- AW9523: IO エキスパンダ ---
    # P0: bit0 TOUCH_RST, bit1 BUS_EN, bit2 AW88298_RST を High
    bit_on(i2c, @aw9523, 0x02, 0b0000_0111)
    # P1: bit0 CAM_RST, bit1 LCD_RST, bit7 BOOST_EN を High
    bit_on(i2c, @aw9523, 0x03, 0b1000_0011)
    # 入出力の向き（1 = 入力）
    write_reg(i2c, @aw9523, 0x04, 0b0001_1000)
    write_reg(i2c, @aw9523, 0x05, 0b0000_1100)
    # P0 をプッシュプル出力に
    write_reg(i2c, @aw9523, 0x11, 0b0001_0000)
    # P0/P1 を LED モードではなく GPIO モードに
    write_reg(i2c, @aw9523, 0x12, 0xFF)
    write_reg(i2c, @aw9523, 0x13, 0xFF)

    # --- AXP2101: 電源管理 IC ---
    # LDO の ON/OFF（ALDO1-4, BLDO1-2, DLDO1 を ON）
    write_reg(i2c, @axp2101, 0x90, 0xBF)
    # 電圧は 0.5V + 0.1V * n。ALDO1 1.8V, ALDO2/3/4 3.3V
    write_reg(i2c, @axp2101, 0x92, 18 - 5)
    write_reg(i2c, @axp2101, 0x93, 33 - 5)
    write_reg(i2c, @axp2101, 0x94, 33 - 5)
    write_reg(i2c, @axp2101, 0x95, 33 - 5)
    set_backlight(i2c, 255)

    # --- LCD のハードウェアリセット（AW9523 P1 bit1）---
    bit_off(i2c, @aw9523, 0x03, 0b0000_0010)
    :timer.sleep(5)
    bit_on(i2c, @aw9523, 0x03, 0b0000_0010)
    :timer.sleep(120)

    :ok
  end

  @doc "バックライトの明るさ（0..255）。AXP2101 の DLDO1 の電圧で調整する。"
  def set_backlight(i2c, 0) do
    bit_off(i2c, @axp2101, 0x90, 0x80)
  end

  def set_backlight(i2c, brightness) when brightness in 1..255 do
    # 255 -> 28 (3.3V), 1 -> 20 (2.5V)
    write_reg(i2c, @axp2101, 0x99, (brightness + 641) >>> 5)
    bit_on(i2c, @axp2101, 0x90, 0x80)
  end

  # --- I2C レジスタ操作 ---

  def read_reg(i2c, addr, reg) do
    case :i2c.read_bytes(i2c, addr, reg, 1) do
      {:ok, <<v>>} -> {:ok, v}
      other -> other
    end
  end

  def write_reg(i2c, addr, reg, value) do
    :ok = :i2c.write_bytes(i2c, addr, reg, value)
  end

  defp bit_on(i2c, addr, reg, mask) do
    {:ok, v} = read_reg(i2c, addr, reg)
    write_reg(i2c, addr, reg, v ||| mask)
  end

  defp bit_off(i2c, addr, reg, mask) do
    {:ok, v} = read_reg(i2c, addr, reg)
    write_reg(i2c, addr, reg, v &&& bnot(mask) &&& 0xFF)
  end
end
