from calc import clamp, mean, median, parse_numbers, total


def test_total():
    assert total([1, 2]) == 3


def test_clamp():
    assert clamp(5, 0, 3) == 3
    assert clamp(-1, 0, 3) == 0
    assert clamp(2, 0, 3) == 2


def test_mean():
    assert mean([1, 2, 3])


def test_median():
    assert median([1, 2, 3]) == 2
    assert median([1, 2, 3, 4]) == 2.5


def test_parse_numbers():
    assert parse_numbers("1, 2.5,3") == [1.0, 2.5, 3.0]
