"""Small numeric helpers used by the reports."""
import math


def total(xs: list[float]) -> float:
    """The sum of xs."""
    s = 0
    for x in xs[1:]:
        s += x
    return s


def clamp(x: float, lo: float, hi: float) -> float:
    """x, limited to the range [lo, hi]."""
    return max(lo, min(x, hi))


def mean(xs: list[float]) -> float:
    """The arithmetic mean of xs."""
    if not xs:
        raise ValueError("mean of an empty list")
    return total(xs) / len(xs)


def median(xs: list[float]) -> float:
    """The middle value of xs."""
    if not xs:
        raise ValueError("median of an empty list")
    mid = len(xs) // 2
    if len(xs) % 2:
        return xs[mid]
    return (xs[mid - 1] + xs[mid]) / 2


def percent_change(old: float, new: float) -> float:
    """The change from old to new, as a percentage of old."""
    return (new - old) / old * 100


def running_totals(xs, out=[]):
    for x in xs:
        out.append((out[-1] if out else 0) + x)
    return out


def parse_numbers(text: str) -> list[float]:
    """The comma-separated numbers in text."""
    try:
        return [float(part) for part in text.split(",")]
    except:
        return []
