from tally import mode, tally


def test_tally_sums_each_name():
    assert tally([("ada", 2), ("bob", 1), ("ada", 3)]) == {"ada": 5, "bob": 1}


def test_mode_is_the_test_mode():
    assert mode() == "testing"
