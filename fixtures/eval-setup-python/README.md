# eval-setup-python

A small tally library for Python 3.12. `.python-version` pins the interpreter, and the code uses the `type` statement, which older versions do not parse.

For local work: `pip install -r requirements-dev.txt`, then `pytest -q`. The tests read `APP_ENV`, which CI sets to `testing`.
