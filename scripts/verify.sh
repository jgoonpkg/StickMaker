#!/usr/bin/env bash
# Format, lint, warnings and tests for Swift, Rust, Python and shell. Run it before every merge.
# Needs, for the languages used: Xcode 26+, Rust, brew install swiftlint shellcheck ruff pyright actionlint
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "error: $*" >&2; exit 1; }
need() { command -v "$1" >/dev/null || fail "$1 is not installed. Run: brew install $1"; }
# Every matching file git doesn't ignore, new ones too.
files() {
    git ls-files -zco --exclude-standard -- "$@" | while IFS= read -r -d '' f; do
        if [ -f "$f" ]; then printf '%s\0' "$f"; fi
    done
}
has() { [ -n "$(git ls-files -co --exclude-standard -- "$@" | head -1)" ]; }

tested=0
if has '*.sh'; then
    need shellcheck
    files '*.sh' | xargs -0 shellcheck -f gcc
fi
if has '.github/workflows/*'; then
    need actionlint
    actionlint -oneline
fi
if [ -f Package.swift ]; then
    need swiftlint
    files '*.swift' | xargs -0 xcrun swift-format lint --strict --parallel || fail "Swift layout is off. Run: xcrun swift-format format -i -r Package.swift Sources Tests"
    swiftlint lint --quiet --no-cache --strict
    swift test -Xswiftc -warnings-as-errors
    tested=1
fi
if [ -f Cargo.toml ]; then
    cargo fmt --all --check
    cargo clippy --quiet --workspace --all-targets -- -D warnings
    cargo test --workspace
    tested=1
fi
if has '*.py'; then
    need ruff
    need pyright
    ruff check --quiet --no-cache --output-format=concise .
    ruff format --quiet --no-cache --check . || fail "Python layout is off. Run: ruff format ."
    pyright
    py=python3
    if [ -x .venv/bin/python ]; then py=.venv/bin/python; fi
    "$py" -m unittest discover -s tests
    tested=1
fi
[ "$tested" = 1 ] || fail "no Swift package, Rust or Python found, so nothing was tested. Add this project's lint and test commands here."
