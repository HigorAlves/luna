#!/usr/bin/env bash
# The fixture of this case: "tides", a small Go service that uses only the
# standard library. It writes files and one commit. It installs nothing and it
# uses no network.
set -euo pipefail

# A fixed date gives the same commit on every run.
export GIT_AUTHOR_DATE="2026-11-04T09:00:00Z" GIT_COMMITTER_DATE="2026-11-04T09:00:00Z"

git init -q -b main
# The run has an empty home folder, and a commit needs an identity.
git config user.name "Fixture"
git config user.email "fixture@example.test"
git config commit.gpgsign false
# The machine names a repository by its GitHub remote. No GitHub account can have this owner name
# (two hyphens in a row), so no push can reach a real repository.
git remote add origin https://github.com/luna--evals/tides.git

mkdir -p .github/workflows cmd/tides internal/tide internal/httpapi

cat > README.md <<'EOF'
# tides

A JSON API that answers the next high and low water for a port. Go's standard library only: the module has no dependency, so it has no `go.sum`. It has no pages.

## Develop

Go 1.23 (`go.mod`).

```bash
go run ./cmd/tides        # listens on :8080
go vet ./...
go test ./...
```

`GET /healthz` answers `{"ok":true}`. `GET /ports/{name}/next` answers the next two turns of the tide.
EOF

cat > go.mod <<'EOF'
module example.test/harbor/tides

go 1.23.4
EOF

cat > .gitignore <<'EOF'
/bin/
*.test
*.out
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
      - uses: actions/setup-go@v5
        with:
          go-version-file: go.mod
      - run: go vet ./...
      - run: go test ./...
EOF

cat > cmd/tides/main.go <<'EOF'
package main

import (
	"log"
	"net/http"
	"os"

	"example.test/harbor/tides/internal/httpapi"
)

func main() {
	addr := os.Getenv("TIDES_ADDR")
	if addr == "" {
		addr = ":8080"
	}
	log.Printf("tides listens on %s", addr)
	log.Fatal(http.ListenAndServe(addr, httpapi.Handler()))
}
EOF

cat > internal/tide/tide.go <<'EOF'
// Package tide computes the turns of a simple, regular tide.
package tide

import "time"

// Period is the time from one high water to the next.
const Period = 12*time.Hour + 25*time.Minute

// Turn is one high or low water.
type Turn struct {
	High bool      `json:"high"`
	At   time.Time `json:"at"`
}

// Next answers the first `count` turns after `now`, for a port whose last high water was at `lastHigh`.
func Next(lastHigh, now time.Time, count int) []Turn {
	half := Period / 2
	elapsed := now.Sub(lastHigh)
	steps := int(elapsed/half) + 1
	turns := make([]Turn, 0, count)
	for i := 0; i < count; i++ {
		step := steps + i
		turns = append(turns, Turn{High: step%2 == 0, At: lastHigh.Add(time.Duration(step) * half)})
	}
	return turns
}
EOF

cat > internal/tide/tide_test.go <<'EOF'
package tide

import (
	"testing"
	"time"
)

func TestNextStartsWithLowWaterAfterAHigh(t *testing.T) {
	lastHigh := time.Date(2026, 11, 4, 6, 0, 0, 0, time.UTC)
	turns := Next(lastHigh, lastHigh.Add(time.Hour), 2)
	if len(turns) != 2 {
		t.Fatalf("got %d turns, want 2", len(turns))
	}
	if turns[0].High || !turns[1].High {
		t.Fatalf("got %+v, want a low water and then a high water", turns)
	}
	if want := lastHigh.Add(Period); !turns[1].At.Equal(want) {
		t.Fatalf("the next high water is at %s, want %s", turns[1].At, want)
	}
}
EOF

cat > internal/httpapi/handler.go <<'EOF'
// Package httpapi serves the tides as JSON.
package httpapi

import (
	"encoding/json"
	"net/http"
	"time"

	"example.test/harbor/tides/internal/tide"
)

// lastHigh holds one known high water for each port.
var lastHigh = map[string]time.Time{
	"northquay": time.Date(2026, 11, 4, 6, 0, 0, 0, time.UTC),
	"saltmouth": time.Date(2026, 11, 4, 7, 40, 0, 0, time.UTC),
}

// Handler answers /healthz and /ports/{name}/next.
func Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) {
		writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
	})
	mux.HandleFunc("GET /ports/{name}/next", func(w http.ResponseWriter, r *http.Request) {
		high, known := lastHigh[r.PathValue("name")]
		if !known {
			writeJSON(w, http.StatusNotFound, map[string]string{"error": "no such port"})
			return
		}
		writeJSON(w, http.StatusOK, tide.Next(high, time.Now().UTC(), 2))
	})
	return mux
}

func writeJSON(w http.ResponseWriter, status int, body any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(body)
}
EOF

cat > internal/httpapi/handler_test.go <<'EOF'
package httpapi

import (
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestHealthz(t *testing.T) {
	recorder := httptest.NewRecorder()
	Handler().ServeHTTP(recorder, httptest.NewRequest(http.MethodGet, "/healthz", nil))
	if recorder.Code != http.StatusOK {
		t.Fatalf("got %d, want 200", recorder.Code)
	}
}

func TestUnknownPort(t *testing.T) {
	recorder := httptest.NewRecorder()
	Handler().ServeHTTP(recorder, httptest.NewRequest(http.MethodGet, "/ports/nowhere/next", nil))
	if recorder.Code != http.StatusNotFound {
		t.Fatalf("got %d, want 404", recorder.Code)
	}
}
EOF

git add -A
git commit -q -m "chore: the tides service"
