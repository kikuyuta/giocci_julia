defmodule GiocciJulia.Calc do
  @moduledoc """
  ジュリア集合の計算ワーカー。z_{n+1} = z_n^2 + c を反復し、色を付けて返す。

  このモジュールは Giocci の Engine（BEAM）に送られ、CoreS3（AtomVM）と Engine の
  両方で同じコードが動く。そのため、必要な関数はすべてこの中に置き、`String`、
  `Regex`、Elixir の `Logger` など AtomVM にないものは使わない。

  ## 固定小数点

  値は 2^12 倍した整数（Q12）で持つ。1.0 は 4096。AtomVM では float の計算が
  遅いため。|z|^2 <= 4 のあいだは x * x や x * y が 2^26 に収まり、AtomVM
  （32 ビット）の即値の整数（±2^27 程度まで）で計算できる。

  ## 依頼（req）

      %{
        c: {cr, ci},            # ジュリア集合の c（Q12）
        origin: {re0, im0},     # 画素 (0, 0) の座標（Q12）
        step: d,                # 1 画素あたりの幅（Q12）
        y: py,                  # 最初の行の画素の y
        stride: s,              # 点の間隔（画素）
        nx: w, ny: h,           # 横・縦の点の数
        max_iter: n             # 1..255
      }

  画素 (px, py) の座標は re = re0 + px * d、im = im0 - py * d。

  ## 結果

  LCD にそのまま送れる画素の行。各点を色（RGB565、上位バイトが先）にし、横に
  `stride` 画素ぶん繰り返す。1 行は nx * stride * 2 バイト（画面の幅いっぱいなら
  640 バイト）で、ny 行並ぶ。縦の繰り返しは描く側が行う。

  色は、脱出が早い順に 暗い紫 → マゼンタ → 橙 → 黄 → 白。脱出しなかった点は黒。
  """

  @behaviour GenServer

  import Bitwise

  @shift 12
  @one 1 <<< @shift
  @half_one @one >>> 1
  # |z|^2 > 4 で脱出（Q24）
  @four 4 <<< (2 * @shift)

  @doc "1.0 に当たる整数。"
  def one, do: @one

  @doc "float（または整数）を Q12 にする。"
  def to_fixed(v), do: round(v * @one)

  # --- 計算 ---

  @doc """
  `req` の点を計算して色を付ける。`{画素の行のバイナリ, かかった時間（µs）}` を返す。
  Engine では Giocci からこの関数が呼ばれる。
  """
  def compute(req) do
    t0 = :erlang.monotonic_time(:microsecond)
    bin = pixels(req)
    {bin, :erlang.monotonic_time(:microsecond) - t0}
  end

  @doc "`req` の点を計算し、点ごとの反復回数（1 バイトずつ）のバイナリを返す。"
  def grid(req), do: grid(req, :erlang.list_to_tuple(:lists.seq(0, req.max_iter)))

  @doc "`req` の点を計算し、色を付けた画素の行のバイナリを返す。"
  def pixels(req), do: grid(req, blocks(palette(req.max_iter), req.stride))

  # out: 反復回数 n を、結果に入れるもの（1 バイトの整数か、画素のバイナリ）に
  # 変えるタプル
  defp grid(req, out) do
    # AtomVM では map の参照が重いので、ここで 1 回だけ取り出し、
    # 内側のループには引数で渡す
    %{
      c: {cr, ci},
      origin: {re0, im0},
      step: d,
      y: py,
      stride: s,
      nx: nx,
      ny: ny,
      max_iter: max
    } = req

    # 行ごとに変わらない値
    row = {cr, ci, re0, s * d, nx, max, out}
    rows(row, im0 - py * d, s * d, ny, [])
  end

  # 1 行ずつバイナリにして溜める。全部の点を 1 本のリストに溜めると、
  # AtomVM（PSRAM なしの ESP32-S3）ではヒープが足りなくなる
  defp rows(_row, _im, _dim, 0, acc), do: :erlang.list_to_binary(:lists.reverse(acc))

  defp rows(row, im, dim, left, acc) do
    {cr, ci, re0, dre, nx, max, out} = row
    points = cols(cr, ci, re0, im, dre, max, out, nx, [])
    bin = :erlang.list_to_binary(:lists.reverse(points))
    rows(row, im - dim, dim, left - 1, [bin | acc])
  end

  defp cols(_cr, _ci, _re, _im, _dre, _max, _out, 0, acc), do: acc

  defp cols(cr, ci, re, im, dre, max, out, left, acc) do
    n = escape(re, im, cr, ci, max)
    cols(cr, ci, re + dre, im, dre, max, out, left - 1, [elem(out, n) | acc])
  end

  @doc """
  z0 = x + yi、c = cx + cyi から反復し、|z|^2 > 4 になるまでの回数を返す。
  `max` 回で脱出しなければ `max`。すべて Q12。
  """
  def escape(x, y, cx, cy, max), do: escape(x, y, cx, cy, 0, max)

  defp escape(_x, _y, _cx, _cy, max, max), do: max

  defp escape(x, y, cx, cy, n, max) do
    x2 = x * x
    y2 = y * y

    if x2 + y2 > @four do
      n
    else
      # 2xy / 2^12 = xy / 2^11。>>> は負の数を -∞ 向きに丸めるので、
      # y と -y で結果が対称にならない。div（0 向きに丸める）で対称にする
      ny = div(x * y, @half_one) + cy
      nx = ((x2 - y2) >>> @shift) + cx
      escape(nx, ny, cx, cy, n + 1, max)
    end
  end

  # --- 色付け ---

  @doc "反復回数 0..max の色（RGB565 の整数）のタプル。max は黒。"
  def palette(max) do
    :erlang.list_to_tuple(for n <- :lists.seq(0, max), do: color(n, max))
  end

  @doc "各色を `b` 画素ぶん並べたバイナリのタプル。"
  def blocks(palette, b) do
    :erlang.list_to_tuple(for c <- :erlang.tuple_to_list(palette), do: :binary.copy(<<c::16>>, b))
  end

  defp color(max, max), do: 0

  defp color(n, max) do
    # 0..1023 を 4 つの区間に分ける
    k = div(n * 1024, max)
    segment(div(k, 256), rem(k, 256))
  end

  # t は区間の中での位置（0..255）。内側の黒と区別できるように、暗い紫から始める
  defp segment(0, t), do: rgb(48 + div(t, 2), 0, 64 + div(t * 3, 4))
  defp segment(1, t), do: rgb(176 + div(t, 4), 0, 255 - t)
  defp segment(2, t), do: rgb(240 + div(t, 16), div(t * 3, 4), 0)
  defp segment(3, t), do: rgb(255, 192 + div(t, 4), t)

  defp rgb(r, g, b), do: (r &&& 0xF8) <<< 8 ||| (g &&& 0xFC) <<< 3 ||| b >>> 3

  # --- GenServer（CoreS3 で計算するとき） ---
  # Engine に送るモジュールを小さくするため、`use GenServer` は使わずに書く。

  @doc false
  def child_spec(arg) do
    # 計算の途中でもすぐ止められるように :brutal_kill にする
    %{id: __MODULE__, start: {__MODULE__, :start_link, [arg]}, shutdown: :brutal_kill}
  end

  def start_link(arg \\ []) do
    GenServer.start_link(__MODULE__, arg, name: __MODULE__)
  end

  @impl true
  def init(_arg), do: {:ok, %{}}

  @impl true
  def handle_call({:compute, req}, _from, state) do
    {:reply, compute(req), state}
  end

  @impl true
  def handle_cast(_msg, state), do: {:noreply, state}

  # AtomVM の gen_server は handle_info/2 があるか確かめずに呼ぶ
  @impl true
  def handle_info(_msg, state), do: {:noreply, state}
end
