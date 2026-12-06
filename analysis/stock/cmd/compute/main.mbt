// 纯计算版本：在程序内部用 LCG 生成 200 万根 K 线，再跑同一套指标与回测。
// 用于对比 native / wasm-gc(V8) / js(V8) 三种后端的运行速度。
///|
struct Bars {
  h : FixedArray[Double]
  c : FixedArray[Double]
}

///|
/// 64 位 LCG（Knuth MMIX 常数），返回 (新状态, [0,1) 的 double)
fn lcg(state : Int64) -> (Int64, Double) {
  let s = state * 6364136223846793005L + 1442695040888963407L
  (s, ((s >> 11) & 0x1FFFFFFFFFFFFFL).to_double() / 9007199254740992.0)
}

///| box-muller 变换生成正态分布
fn normal(st0 : Int64, sigma : Double) -> (Int64, Double) {
  let mut st = st0
  let (s1, u1) = lcg(st)
  let (s2, u2) = lcg(s1)
  st = s2
  let u = if u1 > 0.0000000001 { u1 } else { 0.0000000001 }
  let r = (-2.0 * @math.ln(u)).sqrt()
  (st, r * @math.cos(2.0 * 3.141592653589793 * u2) * sigma)
}

///|
fn max(a : Double, b : Double) -> Double {
  if a > b {
    a
  } else {
    b
  }
}

///|
fn gen_bars(n : Int) -> Bars {
  let h = FixedArray::make(n, 0.0)
  let c = FixedArray::make(n, 0.0)
  let mut st = 42L
  let mut price = 100.0
  let mut prev = 100.0
  for i in 0..<n {
    let (st1, r) = normal(st, 0.0008)
    prev = price
    price = price * @math.exp(r)
    c[i] = price
    let (st2, spread) = normal(st1, 0.0015)
    st = st2
    h[i] = max(prev, price) * (1.0 + (if spread < 0.0 { -spread } else { spread }))
  }
  { h, c }
}

///|
/// 滑动窗口简单均线（与 pandas rolling().mean() 相同的在线加减算法）
fn sma(c : FixedArray[Double], w : Int32) -> FixedArray[Double] {
  let n = c.length()
  let out = FixedArray::make(n, 0.0)
  let mut sum = 0.0
  for i in 0..<n {
    sum += c[i]
    if i >= w {
      sum -= c[i - w]
    }
    if i >= w - 1 {
      out[i] = sum / w.to_double()
    }
  }
  out
}

///|
/// EMA，等价于 pandas ewm(span=w, adjust=False).mean()
fn ema(c : FixedArray[Double], span : Int32) -> FixedArray[Double] {
  let n = c.length()
  let out = FixedArray::make(n, 0.0)
  let alpha = 2.0 / (span + 1).to_double()
  out[0] = c[0]
  for i in 1..<n {
    out[i] = alpha * c[i] + (1.0 - alpha) * out[i - 1]
  }
  out
}

///|
/// 滚动总体标准差（两遍法，窗口小，O(n*w) 可接受）
fn rolling_std(c : FixedArray[Double], w : Int32) -> FixedArray[Double] {
  let n = c.length()
  let out = FixedArray::make(n, 0.0)
  for i in (w - 1)..<n {
    let mut m = 0.0
    for j in (i - w + 1)..<=i {
      m += c[j]
    }
    m = m / w.to_double()
    let mut s = 0.0
    for j in (i - w + 1)..<=i {
      let d = c[j] - m
      s += d * d
    }
    out[i] = (s / w.to_double()).sqrt()
  }
  out
}

///|
/// Wilder 平滑（alpha=1/14），从 start 开始递推
fn wilder(
  x : FixedArray[Double],
  alpha : Double,
  start : Int32,
) -> FixedArray[Double] {
  let n = x.length()
  let out = FixedArray::make(n, 0.0)
  out[start] = x[start]
  for i in (start + 1)..<n {
    out[i] = alpha * x[i] + (1.0 - alpha) * out[i - 1]
  }
  out
}

///|
fn analyze(b : Bars) -> Unit {
  let n = b.c.length()
  let c = b.c
  let t_compute = @bench.monotonic_clock_start()
  let sma20 = sma(c, 20)
  let sma50 = sma(c, 50)
  let sma200 = sma(c, 200)
  let std20 = rolling_std(c, 20)
  let z = (c[n - 1] - sma20[n - 1]) / std20[n - 1]
  let ema12 = ema(c, 12)
  let ema26 = ema(c, 26)
  let macd = FixedArray::makei(n, fn(i) { ema12[i] - ema26[i] })
  let signal = ema(macd, 9)
  let hist = macd[n - 1] - signal[n - 1]
  // RSI(14)
  let gain = FixedArray::make(n, 0.0)
  let loss = FixedArray::make(n, 0.0)
  let logret = FixedArray::make(n, 0.0)
  for i in 1..<n {
    let d = c[i] - c[i - 1]
    gain[i] = if d > 0.0 { d } else { 0.0 }
    loss[i] = if d < 0.0 { -d } else { 0.0 }
    logret[i] = @math.ln(c[i] / c[i - 1])
  }
  let ag = wilder(gain, 1.0 / 14.0, 1)
  let al = wilder(loss, 1.0 / 14.0, 1)
  let rsi = 100.0 - 100.0 / (1.0 + ag[n - 1] / al[n - 1])
  // 滚动 60 根最高价（朴素双重循环，约 120M 次比较）
  let hh_all = FixedArray::make(n, 0.0)
  for i in 59..<n {
    let mut m = b.h[i - 59]
    for j in (i - 58)..<=i {
      if b.h[j] > m {
        m = b.h[j]
      }
    }
    hh_all[i] = m
  }
  // 回测：SMA50 > SMA200 时持多（信号滞后一根），否则空仓
  let pos = FixedArray::make(n, 0.0)
  for i in 200..<n {
    pos[i] = if sma50[i] > sma200[i] { 1.0 } else { 0.0 }
  }
  let strat = FixedArray::make(n, 0.0)
  for i in 1..<n {
    strat[i] = pos[i - 1] * logret[i]
  }
  // 换手次数 = 相邻 pos 的变化次数
  let mut trades = 0
  for i in 1..<n {
    if pos[i] != pos[i - 1] {
      trades += 1
    }
  }
  let mut equity = 1.0
  let mut peak = 1.0
  let mut mdd = 0.0
  let mut s_sum = 0.0
  let mut s_sq = 0.0
  for i in 0..<n {
    equity *= 1.0 + strat[i]
    if equity > peak {
      peak = equity
    }
    let dd = 1.0 - equity / peak
    if dd > mdd {
      mdd = dd
    }
    s_sum += strat[i]
    s_sq += strat[i] * strat[i]
  }
  let mean = s_sum / n.to_double()
  let variance = s_sq / n.to_double() - mean * mean
  let ann = (240 * 252).to_double()
  let vol = variance.sqrt() * ann.sqrt()
  let sharpe = mean * ann / vol
  let years = n.to_double() / ann
  let cagr = @math.pow(equity, 1.0 / years) - 1.0
  let dt = @bench.monotonic_clock_end(t_compute)
  println("  compute    \{ms(dt)} ms")
  println(
    "  last: sma20=\{sma20[n - 1]} sma200=\{sma200[n - 1]} z=\{z} macd=\{macd[n - 1]} signal=\{signal[n - 1]} hist=\{hist} rsi=\{rsi} hh60=\{hh_all[n - 1]}",
  )
  println(
    "  backtest: total_return=\{equity - 1.0} cagr=\{cagr} vol=\{vol} sharpe=\{sharpe} maxdd=\{mdd} trades=\{trades} bh_ret=\{c[n - 1] / c[0] - 1.0}",
  )
}

///|
/// 秒 -> 毫秒，保留 1 位小数
fn ms(sec : Double) -> Double {
  (sec * 10000.0).round() / 10.0
}

///|
async fn main {
  let t0 = @bench.monotonic_clock_start()
  let bars = gen_bars(2_000_000)
  let t_gen = @bench.monotonic_clock_end(t0)
  println("rows=\{bars.c.length()} gen=\{ms(t_gen)} ms")
  analyze(bars)
}
