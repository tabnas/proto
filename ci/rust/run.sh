#!/usr/bin/env bash
# Rust port gate. Kept in one script so local and hosted validation cannot
# quietly drift apart: .github/workflows/rust.yml runs this file, and so can
# you. `make test-rs` is the fast inner loop; this is the full gate.
#
# Every dependency comes from crates.io, at the version rs/Cargo.lock
# records: the engine (`tabnas-parser`) and, for the tests, the ABNF
# compiler (`tabnas-abnf`, with the `tabnas-bnf` it depends on), which
# tests/grammar_spec_test.rs uses to regenerate rs/proto-grammar.json
# and fail when it is stale, and the shared fixture runner
# (`tabnas-support`). No checkout beside this one is read. The crate is
# built and tested against what a consumer of it gets.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT/rs"

# Run through the MSRV toolchain when one is available. The workflow
# installs it explicitly, but a contributor running this script gets
# whatever `cargo` is on their PATH -- and a newer toolchain accepts code
# and formatting that the MSRV rejects, so the "local and hosted cannot
# drift" claim this script exists for would hold everywhere except the
# compiler version. Loud rather than silent when the toolchain is absent,
# because a quiet fallback is the drift.
#
# `rustup` treats `1.85` and `1.85.1` as DISTINCT versioned channels. A
# machine carrying only `1.85.1-x86_64-unknown-linux-gnu` satisfies the
# MSRV and matches the check below, but `cargo +1.85` on it does not run
# that toolchain: it resolves the `1.85` channel, finds it absent, and
# tries to DOWNLOAD it. So capture the full name of the toolchain that
# matched and run cargo through that name, never through the
# `major.minor` prefix that only happened to match it.
MSRV=$(awk -F'"' '/^rust-version = /{print $2; exit}' Cargo.toml)
CARGO=(cargo)
if [[ -n "$MSRV" ]]; then
  MSRV_RE=$(printf '%s' "$MSRV" | sed 's/\./\\./g')
  TOOLCHAIN=""
  if command -v rustup >/dev/null 2>&1; then
    # `|| true` because NO MATCH IS THE NORMAL CASE this block handles.
    # `grep` exits 1 when it matches nothing, `set -o pipefail` makes
    # that the pipeline's status, and `set -e` would then kill the script
    # on the assignment, silently, before the warning below ever prints.
    TOOLCHAIN=$(rustup toolchain list 2>/dev/null \
      | awk '{print $1}' \
      | grep -E "^${MSRV_RE}([.-]|$)" \
      | head -n 1) || true
  fi
  if [[ -n "$TOOLCHAIN" ]]; then
    CARGO=(cargo "+$TOOLCHAIN")
    # Say which toolchain ran, POSITIVELY, not only which one is missing.
    # The absence warning below is useless for telling a green run from a
    # run that never happened here: a contributor who reaches for plain
    # `cargo clippy` instead of this script gets the newer toolchain,
    # sees green, and reports this gate as passing. Printing the selected
    # toolchain makes the two runs tell themselves apart in the log.
    echo "using MSRV toolchain $TOOLCHAIN" >&2
  else
    echo "warning: MSRV $MSRV is not installed; running on $(rustc --version 2>/dev/null)" >&2
    echo "         install it with: rustup toolchain install $MSRV" >&2
    echo "         a newer toolchain can accept what $MSRV rejects" >&2
  fi
fi

# `--locked` on every command that resolves. The committed rs/Cargo.lock is
# the resolution this gate tests, and cargo refuses to run where it would
# have to change it: a version bump, or a dependency added, removed or
# moved, without its lock fails here rather than passing on a lock the
# runner rewrote. Moving a dependency to a newer release is a commit of
# rs/Cargo.toml and rs/Cargo.lock together, never a side effect of a run.
"${CARGO[@]}" fmt --check
"${CARGO[@]}" build --locked --all-targets
"${CARGO[@]}" test --locked --all-targets
# `--all-targets` does NOT include doctests -- cargo documents the
# selector as "Test all targets (does not include doctests)" -- so a
# broken example in the crate docs, and in the README, which is
# doctested, passes a gate that only runs it.
"${CARGO[@]}" test --locked --doc
"${CARGO[@]}" clippy --locked --all-targets --all-features -- -D warnings
