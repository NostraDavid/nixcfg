from nagini_contracts.contracts import Ensures, Requires, Result


def add(a: int, b: int) -> int:
    Requires(a >= 0)
    Ensures(Result() == a + b)
    return a + b
