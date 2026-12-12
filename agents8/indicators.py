"""Vectorised indicators (Wilder smoothing like MT5)."""
import numpy as np


def rma(x, n):
    out = np.full(len(x), np.nan)
    if len(x) < n:
        return out
    out[n - 1] = np.nanmean(x[:n])
    a = 1.0 / n
    for i in range(n, len(x)):
        out[i] = out[i - 1] + a * (x[i] - out[i - 1])
    return out


def sma(x, n):
    out = np.full(len(x), np.nan)
    if len(x) < n:
        return out
    c = np.cumsum(np.insert(x, 0, 0.0))
    out[n - 1:] = (c[n:] - c[:-n]) / n
    return out


def rolling_std(x, n):
    out = np.full(len(x), np.nan)
    for i in range(n - 1, len(x)):
        out[i] = np.std(x[i - n + 1:i + 1])
    return out


def true_range(h, l, c):
    pc = np.roll(c, 1)
    pc[0] = c[0]
    return np.maximum(h - l, np.maximum(np.abs(h - pc), np.abs(l - pc)))


def atr(h, l, c, n):
    return rma(true_range(h, l, c), n)


def adx(h, l, c, n):
    up = h - np.roll(h, 1)
    dn = np.roll(l, 1) - l
    up[0] = dn[0] = 0
    pdm = np.where((up > dn) & (up > 0), up, 0.0)
    mdm = np.where((dn > up) & (dn > 0), dn, 0.0)
    tr = rma(true_range(h, l, c), n)
    with np.errstate(divide="ignore", invalid="ignore"):
        pdi = 100 * rma(pdm, n) / tr
        mdi = 100 * rma(mdm, n) / tr
        dx = 100 * np.abs(pdi - mdi) / (pdi + mdi)
    dx = np.nan_to_num(dx)
    ad = np.full(len(c), np.nan)
    start = 2 * n - 1
    if len(c) > start:
        ad[start] = np.mean(dx[n:start + 1])
        for i in range(start + 1, len(c)):
            ad[i] = (ad[i - 1] * (n - 1) + dx[i]) / n
    return ad, pdi, mdi


def rsi(c, n):
    d = np.diff(c, prepend=c[0])
    g = rma(np.where(d > 0, d, 0.0), n)
    lo = rma(np.where(d < 0, -d, 0.0), n)
    with np.errstate(divide="ignore", invalid="ignore"):
        rs = g / lo
        r = 100 - 100 / (1 + rs)
    return np.where(lo == 0, 100.0, r)


def ema(x, n):
    out = np.full(len(x), np.nan)
    if len(x) < n:
        return out
    out[n - 1] = np.mean(x[:n])
    a = 2.0 / (n + 1)
    for i in range(n, len(x)):
        out[i] = out[i - 1] + a * (x[i] - out[i - 1])
    return out


def last_valid(a, default=0.0):
    a = np.asarray(a, dtype=float)
    v = a[~np.isnan(a)]
    return float(v[-1]) if len(v) else default
