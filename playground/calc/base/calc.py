"""Small numeric helpers used by the reports."""


def total(xs: list[float]) -> float:
    """The sum of xs."""
    return sum(xs)


def clamp(x: float, lo: float, hi: float) -> float:
    """x, limited to the range [lo, hi]."""
    return max(lo, min(x, hi))
