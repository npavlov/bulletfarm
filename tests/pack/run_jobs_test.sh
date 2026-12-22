# Contract: tests/run.sh -j runs several files at a time and still reports
# every failure, and a changed repository.
. "$(dirname "$0")/../helpers.sh"
t_scratch
copy="$T_SCRATCH/repo"
mkdir -p "$copy/tests/pack" "$copy/tests/pipeline"
cp -f "$T_ROOT/tests/run.sh" "$T_ROOT/tests/helpers.sh" "$copy/tests/"
git -C "$copy" init -q
# Each of the two waits for the other, so they pass only side by side.
for pair in "a b" "b a"; do
  set -- $pair
  printf ': > "%s/%s"\nfor ((n=0;n<100;n++)); do [ -e "%s/%s" ] && exit 0; sleep 0.1; done\nexit 1\n' "$T_SCRATCH" "$1" "$T_SCRATCH" "$2" > "$copy/tests/pack/$1_test.sh"
done
git -C "$copy" add -A
run() { env -u BF_TEST_JOBS "$BASH" "$copy/tests/run.sh" "$@"; }
t_status 'two files run at the same time' 0 run -j 2
t_contains 'and are counted' '2 test files passed, 0 failed' "$T_OUT"
printf 'echo "why it failed"\nexit 1\n' > "$copy/tests/pipeline/broken_test.sh"
t_status 'a failure fails the run' 1 run -j 3
t_contains 'it is named' 'failed: tests/pipeline/broken_test.sh' "$T_OUT"
t_contains 'with its output' 'why it failed' "$T_OUT"
t_contains 'and the others still count' '2 test files passed, 1 failed' "$T_OUT"
printf ': > "%s/left-behind"\n' "$copy" > "$copy/tests/pipeline/broken_test.sh"
t_status 'a changed repository fails the run' 1 run -j 3
t_contains 'and says so' 'a test changed the repository' "$T_OUT"
for bad in 0 x ''; do t_status "-j '$bad'" 2 run -j "$bad"; done
t_status '-j alone' 2 run -j
t_done
