"""
The sums behind rs3_dropsim, standard library only.

Binomial tails come from the regularised incomplete beta function and Poisson tails from the
regularised incomplete gamma function, both by the continued fractions Numerical Recipes uses, so
an exact interval costs a few dozen evaluations instead of a walk over every kill count.
"""

import math

TINY = 1e-300
EPS = 1e-14


def _tiny(v):
    return v if abs(v) > TINY else TINY


def _betacf(a, b, x):
    """The continued fraction in the incomplete beta function, by the modified Lentz method."""
    qab, qap, qam = a + b, a + 1, a - 1
    c, d = 1.0, 1 / _tiny(1 - qab * x / qap)
    h = d
    for m in range(1, 5000):
        m2 = 2 * m
        aa = m * (b - m) * x / ((qam + m2) * (a + m2))
        d = 1 / _tiny(1 + aa * d)
        c = _tiny(1 + aa / c)
        h *= d * c
        aa = -(a + m) * (qab + m) * x / ((a + m2) * (qap + m2))
        d = 1 / _tiny(1 + aa * d)
        c = _tiny(1 + aa / c)
        step = d * c
        h *= step
        if abs(step - 1) < EPS:
            break
    return h


def betainc(a, b, x):
    """The regularised incomplete beta function I_x(a, b)."""
    if x <= 0:
        return 0.0
    if x >= 1:
        return 1.0
    front = math.exp(math.lgamma(a + b) - math.lgamma(a) - math.lgamma(b)
                     + a * math.log(x) + b * math.log1p(-x))
    if x < (a + 1) / (a + b + 2):
        return front * _betacf(a, b, x) / a
    return 1 - front * _betacf(b, a, 1 - x) / b


def binom_le(k, n, p):
    """P(X <= k) for X ~ Binomial(n, p)."""
    if k < 0:
        return 0.0
    if k >= n:
        return 1.0
    return 1 - betainc(k + 1, n - k, p)


def binom_ge(k, n, p):
    """P(X >= k)."""
    if k <= 0:
        return 1.0
    if k > n:
        return 0.0
    return betainc(k, n - k + 1, p)


def _solve(f, lo, hi, target, rising):
    """x in [lo, hi] where the monotone f(x) reaches target."""
    for _ in range(200):
        mid = (lo + hi) / 2
        if (f(mid) < target) == rising:
            lo = mid
        else:
            hi = mid
        if hi - lo < 1e-15 * max(1.0, mid):
            break
    return (lo + hi) / 2


def clopper_pearson(k, n, alpha=0.05):
    """The exact interval for a chance, having seen k in n."""
    if n <= 0:
        return 0.0, 1.0
    lo = 0.0 if k <= 0 else _solve(lambda p: binom_ge(k, n, p), 0.0, 1.0, alpha / 2, True)
    hi = 1.0 if k >= n else _solve(lambda p: binom_le(k, n, p), 0.0, 1.0, alpha / 2, False)
    return lo, hi


def two_sided(k, n, p):
    """The exact two-sided binomial test, central: twice the smaller tail. It's the test the
    Clopper-Pearson interval inverts, so before any adjustment an item is flagged exactly when p
    falls outside its interval."""
    if n <= 0:
        return 1.0
    return min(1.0, 2 * min(binom_le(k, n, p), binom_ge(k, n, p)))


def holm(pvalues):
    """Holm's step-down adjustment, so forty items checked at once don't throw up flags by chance."""
    order = sorted(range(len(pvalues)), key=lambda i: pvalues[i])
    out, running = [0.0] * len(pvalues), 0.0
    for rank, i in enumerate(order):
        running = max(running, min(1.0, (len(pvalues) - rank) * pvalues[i]))
        out[i] = running
    return out


def binom_quantile(q, n, p):
    """The smallest k with P(X <= k) >= q."""
    lo, hi = 0, n
    while lo < hi:
        mid = (lo + hi) // 2
        if binom_le(mid, n, p) >= q:
            hi = mid
        else:
            lo = mid + 1
    return lo


def gammainc(a, x):
    """The regularised lower incomplete gamma function P(a, x)."""
    if x <= 0:
        return 0.0
    front = math.exp(-x + a * math.log(x) - math.lgamma(a))
    if x < a + 1:
        term = total = 1.0 / a
        ap = a
        for _ in range(5000):
            ap += 1
            term *= x / ap
            total += term
            if abs(term) < abs(total) * EPS:
                break
        return total * front
    b = x + 1 - a
    c, d = 1 / TINY, 1 / b
    h = d
    for i in range(1, 5000):
        an = -i * (i - a)
        b += 2
        d = 1 / _tiny(an * d + b)
        c = _tiny(b + an / c)
        step = d * c
        h *= step
        if abs(step - 1) < EPS:
            break
    return 1 - front * h


def garwood(t, alpha=0.05):
    """The exact interval for a Poisson mean, having seen t events."""
    top = t + 20 + 10 * math.sqrt(t + 1)
    lo = 0.0 if t <= 0 else _solve(lambda lam: gammainc(t, lam), 0.0, top, alpha / 2, True)
    hi = _solve(lambda lam: 1 - gammainc(t + 1, lam), 0.0, top, alpha / 2, False)
    return lo, hi


def kills_to_tell(k, n, p, alpha=0.05):
    """About how many more kills, at the rate seen so far, before the gap from p is a real one. A
    normal approximation, so a rough count; None when the rate seen is p's."""
    if p <= 0 or p >= 1:
        return None
    if k == 0:
        need = math.log(alpha / 2) / math.log(1 - p)
    else:
        ratio = k / n / p
        if abs(ratio - 1) < 1e-9:
            return None
        z = 1.959964
        need = z * z * (1 - p) / (p * (ratio - 1) ** 2)
    return max(0, math.ceil(need - n))


def share_by(k, p):
    """The share of players with at least one by kill k."""
    return 1 - (1 - p) ** k


def gap_share(g, p):
    """The share of gaps between two drops that run to g kills or longer."""
    return (1 - p) ** (g - 1)


def dry_share(d, p):
    """The share of players who go d kills or more without one."""
    return (1 - p) ** d


def kills_for(share, p):
    """The kill by which this share of players have one."""
    return math.ceil(math.log(1 - share) / math.log(1 - p))


def pile_miss(p, piles, rewarded=1.0):
    """A kill's chance of missing p on every one of its piles. Only a rewarded share of kills get
    piles at all. Piles a kill can be a measured average, 1.4 say; that is taken as 1 pile on 60%
    of those kills and 2 on 40%."""
    whole = math.floor(piles)
    return 1 - rewarded + rewarded * (1 - p) ** whole * (1 - (piles - whole) * p)


def bunching(mean, seen, p, most):
    """(rewarded share of kills, piles on each) fitting mean piles a kill, and seen, the share of
    kills with an item rolled p on every pile. Evenly spread piles fit the most kills with it,
    piles bunched onto few kills the fewest; most caps the piles a kill."""
    lo = max(mean, 1.0)
    hi = max(lo, float(most))
    share = lambda piles: mean / piles * (1 - pile_miss(p, piles))
    if seen >= share(lo) - 1e-9:
        return mean / lo, lo
    if seen <= share(hi):
        return mean / hi, hi
    for _ in range(60):
        mid = (lo + hi) / 2
        lo, hi = (mid, hi) if share(mid) > seen else (lo, mid)
    return mean / lo, lo


# a pet's threshold steps stop here
CAP = 10


def _steps(k, step, cap=CAP):
    """(kills, numerator) for each stretch of kills 1..k at one numerator."""
    out, start = [], 1
    while start <= k:
        m = min(1 + (start - 1) // step, cap)
        end = k if m == cap else min(k, m * step)
        out.append((end - start + 1, m))
        start = end + 1
    return out


def rising_none(k, p, step, piles=1, cap=CAP, rewarded=1.0):
    """The share of players with none by kill k, when the chance rises a step every step kills."""
    out = 1.0
    for n, m in _steps(k, step, cap):
        out *= pile_miss(min(m * p, 1), piles, rewarded) ** n
    return out


def rising_kills_for(share, p, step, piles=1, cap=CAP, rewarded=1.0):
    """The kill by which this share of players have one, under a rising chance."""
    none, start, m = 1.0, 1, 1
    while True:
        miss = pile_miss(min(m * p, 1), piles, rewarded)
        end = None if m == cap else m * step
        # kills into this stretch until none falls to 1 - share
        need = math.ceil(math.log((1 - share) / none) / math.log(miss)) if miss < 1 else None
        if need is not None and (end is None or start + need - 1 <= end):
            return start + max(need, 1) - 1
        none *= miss ** (end - start + 1)
        start, m = end + 1, m + 1
