#!/usr/bin/env bash
# Regression check for `finc test --cached`: a cached pass must never hide a change.
# Each case first runs green and fills the cache, then changes one thing and runs again.
#   bash scripts/check_test_cache.sh [path/to/finc]
set -euo pipefail
FINC=$(realpath "${1:-bin/finc}")
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
bad=0

run() { # run <dir> [flags]: prints the output, never stops the script
  local p=$1; shift
  (cd "$d" && "$FINC" test --cached --cache-file="$p/cache" "$@" "./$p" 2>&1) || true
}
say() { # say <name> <ok?>
  if [ "$2" = 1 ]; then echo "ok    $1"; else echo "FAIL  $1"; bad=$((bad + 1)); fi
}
has() { if grep -q -- "$2" <<<"$1"; then echo 1; else echo 0; fi; }

# program <dir>: $BODY is the code under test, $TEST the body of the test
program() {
  mkdir -p "$d/$1"
  printf 'package p pure\n\n%s\n' "$BODY" >"$d/$1/p.fc"
  printf 'package p pure\n\nimport "std/testing"\n\n%s\n' "$TEST" >"$d/$1/p_test.fc"
}

# changed <case> <sed expression>: the change breaks the test, so the second run must fail
changed() {
  local out
  out=$(run "$1")
  [ "$(has "$out" '(1 passed, 0 failed')" = 1 ] || { echo "$out"; say "$1: first run is green" 0; return; }
  out=$(run "$1")
  local cached; cached=$(has "$out" '1 cached')
  sed -i -E "$2" "$d/$1/p.fc"
  out=$(run "$1")
  say "$1: the change is seen (cached before the change: $cached)" "$(has "$out" '1 failed')"
}

TEST='func TestF(t *testing.T) { t.AssertEqUint(u64(f(1)), 2, "f(1)") }'

BODY='func g(x u32) u32 { return x + 1 }
func f(x u32) u32 { return g(x) }'
program direct_callee; changed direct_callee 's/x \+ 1/x + 7/'

BODY='func g[T any](a T, b T) T { return b }
func f(x u32) u32 { return g[u32](x, 2) }'
program generic_callee; changed generic_callee 's/return b/return a/'

BODY='const table = [3]u32{1, 2, 3}
func f(x u32) u32 { return table[x] }'
program constant_table; changed constant_table 's/1, 2, 3/1, 9, 3/'

BODY='const K = 1
func g[T any](s const []T) T { return s[K] }
func f(x u32) u32 { a := [6]u32{x, 2, x, x, x, x}; return g[u32](a[:]) }'
program constant_in_generic; changed constant_in_generic 's/K = 1/K = 5/'

BODY='type P struct { v u32 }
func (p const *P) Get() u32 { return p.v + 1 }
func f(x u32) u32 { p := P{v: x}; return p.Get() }'
program method; changed method 's/p\.v \+ 1/p.v + 7/'

# The test is among the first functions and its callee is behind 1200 others: more than
# mir.MaxHashFuncs (1024).
mkdir -p "$d/behind_limit"
for part in 1 2; do
  { echo 'package p pure'; for i in $(seq 600); do echo "func Pad${part}_$i(x u32) u32 { return x + $i }"; done; } >"$d/behind_limit/b$part.fc"
done
BODY='func g(x u32) u32 { return x + 1 }'
program behind_limit
mv "$d/behind_limit/p_test.fc" "$d/behind_limit/a.fc"
printf 'package p pure\n\nimport "std/testing"\n\nfunc f(x u32) u32 { return g(x) }\n%s\n' "$TEST" >"$d/behind_limit/a_test.fc"
rm "$d/behind_limit/a.fc"
changed behind_limit 's/x \+ 1/x + 7/'

# The changed function is 40 calls deep.
BODY='func c0(x u32) u32 { return x + 1 }'$'\n'$(for i in $(seq 40); do echo "func c$i(x u32) u32 { return c$((i - 1))(x) }"; done)'
func f(x u32) u32 { return c40(x) }'
program deep_chain; changed deep_chain 's/x \+ 1/x + 7/'

# Positive cases: what does not matter must stay cached.
BODY='func Other(x u32) u32 { return x + 5 }
func f(x u32) u32 { return x + 1 }'
program unrelated
run unrelated >/dev/null
sed -i 's/x + 5/x + 6/; s/^func f/\/\/ a comment\nfunc f/; s/return x + 1/return   x +  1/' "$d/unrelated/p.fc"
say "unrelated: another function, a comment and spaces keep the cached pass" "$(has "$(run unrelated)" '1 cached')"

# Generator parameters of a property test.
TEST='func PropF(t *testing.T, g *testing.Gen) { x := u32(g.U64() % 100); t.Assert(f(x) > x, "f grows") }'
BODY='func f(x u32) u32 { return x + 1 }'
program prop
run prop --runs=10 --seed=3 >/dev/null
say "prop: same seed and runs are cached" "$(has "$(run prop --runs=10 --seed=3)" '1 cached')"
say "prop: changed --runs runs again" "$(has "$(run prop --runs=11 --seed=3)" '(1 passed')"
say "prop: changed --seed runs again" "$(has "$(run prop --runs=10 --seed=4)" '(1 passed')"

# Compile-time parameters and the tool itself.
TEST='func TestF(t *testing.T) { t.AssertEqUint(u64(f(1)), 2, "f(1)") }'
BODY='const Step u32 = 1
func f(x u32) u32 { return x + Step }'
program define
run define >/dev/null
say "define: changed --define runs again" "$(has "$(run define --define=Step=4)" '(1 passed')"
program tool
run tool >/dev/null
cp "$FINC" "$d/finc-other"; printf 'x' >>"$d/finc-other"
FINC="$d/finc-other"
say "tool: another compiler binary runs again" "$(has "$(run tool)" '(1 passed')"

[ "$bad" = 0 ] && echo "PASS test cache" || { echo "FAIL test cache: $bad"; exit 1; }
