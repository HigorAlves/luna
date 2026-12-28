import os

type Row = tuple[str, int]


def tally(rows: list[Row]) -> dict[str, int]:
    """Sums the amounts of each name."""
    totals: dict[str, int] = {}
    for name, amount in rows:
        totals[name] = totals.get(name, 0) + amount
    return totals


def mode() -> str:
    """The mode the library runs in: CI sets APP_ENV for the tests."""
    return os.environ["APP_ENV"]
