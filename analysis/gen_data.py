# 生成 200 万行合成的分钟级 OHLCV 数据（CSV），数值保留两位小数
import numpy as np, pandas as pd, time
t0 = time.perf_counter()
n = 2_000_000
rng = np.random.default_rng(42)
ret = rng.normal(0.0, 0.0008, n)
close = 100.0 * np.exp(np.cumsum(ret))
open_ = np.concatenate([[close[0]], close[:-1]])
spread = np.abs(rng.normal(0.0, 0.0015, n))
high = np.maximum(open_, close) * (1.0 + spread)
low = np.minimum(open_, close) * (1.0 - spread)
volume = rng.lognormal(10.0, 0.6, n)
ts = 1577922600 + np.arange(n, dtype=np.int64) * 60  # 2020-01-02 09:30 起，每根 1 分钟
df = pd.DataFrame({"ts": ts, "open": open_, "high": high, "low": low, "close": close, "volume": volume})
df.to_csv("bars.csv", index=False, float_format="%.2f")
print(f"generated {len(df)} rows in {time.perf_counter()-t0:.1f}s; close[0]={close[0]:.2f} close[-1]={close[-1]:.2f}")
