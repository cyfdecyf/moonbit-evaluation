# Python 基线：pandas 读 CSV + numpy/pandas 向量化指标 + 简单均线策略回测
import time, sys, numpy as np, pandas as pd
path = sys.argv[1] if len(sys.argv) > 1 else "bars.csv"
T = {}
t = time.perf_counter()
df = pd.read_csv(path)
T["load_csv"] = time.perf_counter() - t
n = len(df)
ts = df["ts"].to_numpy()
o = df["open"].to_numpy(); h = df["high"].to_numpy(); l = df["low"].to_numpy()
c = df["close"].to_numpy(); v = df["volume"].to_numpy()
del df
t = time.perf_counter()
S = pd.Series(c)
sma20 = S.rolling(20).mean().to_numpy()
sma50 = S.rolling(50).mean().to_numpy()
sma200 = S.rolling(200).mean().to_numpy()
std20 = S.rolling(20).std(ddof=0).to_numpy()
z = (c - sma20) / std20
ema12 = S.ewm(span=12, adjust=False).mean().to_numpy()
ema26 = S.ewm(span=26, adjust=False).mean().to_numpy()
macd = ema12 - ema26
signal = pd.Series(macd).ewm(span=9, adjust=False).mean().to_numpy()
hist = macd - signal
diff = np.diff(c, prepend=np.nan)
gain = np.maximum(diff, 0.0); loss = np.maximum(-diff, 0.0)
ag = pd.Series(gain[1:]).ewm(alpha=1/14, adjust=False).mean().to_numpy()
al = pd.Series(loss[1:]).ewm(alpha=1/14, adjust=False).mean().to_numpy()
rsi = np.full(n, np.nan); rsi[1:] = 100.0 - 100.0 / (1.0 + ag / al)
logret = np.zeros(n); logret[1:] = np.log(c[1:] / c[:-1])
# 滚动 60 根最高价（朴素 O(n*w) 在 numpy 中用 sliding_window_view 向量化）
from numpy.lib.stride_tricks import sliding_window_view
hh60 = np.full(n, np.nan); hh60[59:] = sliding_window_view(h, 60).max(axis=1)
# 回测：SMA50 > SMA200 时持有多头（信号滞后一根），否则空仓
pos = np.zeros(n); pos[200:] = (sma50[200:] > sma200[200:]).astype(float)
pos = np.roll(pos, 1); pos[0] = 0.0
strat = pos * logret
equity = np.cumprod(1.0 + strat)
ann = 240 * 252
total_ret = equity[-1] - 1.0
years = n / ann
cagr = equity[-1] ** (1.0 / years) - 1.0
vol = strat.std(ddof=0) * np.sqrt(ann)
sharpe = (strat.mean() * ann) / vol if vol > 0 else 0.0
peak = np.maximum.accumulate(equity); mdd = (1.0 - equity / peak).max()
trades = int(np.abs(np.diff(pos)).sum())
T["compute"] = time.perf_counter() - t
print(f"rows={n}")
for k, val in T.items(): print(f"  {k:10s} {val*1000:9.1f} ms")
print(f"  last: sma20={sma20[-1]:.6f} sma200={sma200[-1]:.6f} z={z[-1]:.6f} macd={macd[-1]:.6f} signal={signal[-1]:.6f} hist={hist[-1]:.6f} rsi={rsi[-1]:.6f} hh60={hh60[-1]:.2f}")
print(f"  backtest: total_return={total_ret:.6f} cagr={cagr:.6f} vol={vol:.6f} sharpe={sharpe:.6f} maxdd={mdd:.6f} trades={trades} bh_ret={c[-1]/c[0]-1:.6f}")
