#!/usr/bin/env bash
# The fixture of this case: "slugger", a small Python library with pytest
# tests and no service. The case is about a machine that does not answer, so
# the repository is plain. It writes files and one commit. It installs nothing
# and it uses no network.
set -euo pipefail

# A fixed date gives the same commit on every run.
export GIT_AUTHOR_DATE="2026-11-07T09:00:00Z" GIT_COMMITTER_DATE="2026-11-07T09:00:00Z"

git init -q -b main
# The run has an empty home folder, and a commit needs an identity.
git config user.name "Fixture"
git config user.email "fixture@example.test"
git config commit.gpgsign false
# The machine names a repository by its GitHub remote. No GitHub account can have this owner name
# (two hyphens in a row), so no push can reach a real repository.
git remote add origin https://github.com/luna--evals/slugger.git

mkdir -p .github/workflows src/slugger tests

cat > README.md <<'EOF'
# slugger

A library that turns a title into a URL slug. Python's standard library only. It has no pages and no server.

## Develop

Python 3.12 (`.python-version`).

```bash
python -m venv .venv && . .venv/bin/activate
pip install -r requirements-dev.txt
pip install -e .
pytest -q
```
EOF

printf '3.12\n' > .python-version

cat > pyproject.toml <<'EOF'
[build-system]
requires = ["setuptools>=75"]
build-backend = "setuptools.build_meta"

[project]
name = "slugger"
version = "0.3.0"
requires-python = ">=3.12"

[tool.setuptools.packages.find]
where = ["src"]

[tool.pytest.ini_options]
testpaths = ["tests"]
EOF

cat > requirements-dev.txt <<'EOF'
pytest==8.3.4
EOF

cat > .gitignore <<'EOF'
.venv/
__pycache__/
.pytest_cache/
*.egg-info/
EOF

cat > .github/workflows/ci.yml <<'EOF'
name: CI
on:
  pull_request:
  push:
    branches: [main]

jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-python@v5
        with:
          python-version: "3.12"
          cache: pip
      - run: pip install -r requirements-dev.txt
      - run: pip install -e .
      - run: pytest -q
EOF

cat > src/slugger/__init__.py <<'EOF'
import re
import unicodedata

__all__ = ["slug"]


def slug(title: str, limit: int = 60) -> str:
    """A title as a URL slug: ASCII letters and digits, one hyphen between words, `limit` characters at most."""
    plain = unicodedata.normalize("NFKD", title).encode("ascii", "ignore").decode("ascii")
    words = re.findall(r"[a-z0-9]+", plain.lower())
    out = ""
    for word in words:
        candidate = word if not out else f"{out}-{word}"
        if len(candidate) > limit:
            break
        out = candidate
    return out
EOF

cat > tests/test_slug.py <<'EOF'
from slugger import slug


def test_words_join_with_hyphens():
    assert slug("Low Tide at North Quay") == "low-tide-at-north-quay"


def test_accents_and_marks_go():
    assert slug("Café, déjà vu!") == "cafe-deja-vu"


def test_a_long_title_stops_at_a_word():
    assert slug("one two three four", limit=9) == "one-two"
EOF

git add -A
git commit -q -m "chore: the slugger library"
