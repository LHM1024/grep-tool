#!/bin/sh
# Linux benchmark: GNU grep -F vs this project, launched concurrently.
# Optional overrides: NATIVE_GREP, GREP_TOOL, CXX.
set -u
export LC_ALL=C
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd) || exit 2
ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd) || exit 2
SAMPLE="$ROOT/samples/benchmark.txt"
PATTERN="BENCHMARK_NEEDLE_7F3A9C"
ROUNDS=7
WARMUP=2
NATIVE=${NATIVE_GREP:-grep}
usage() {
    printf '%s\n' "Usage: sh bench/bench.sh [-f FILE] [-p PATTERN] [-r ROUNDS] [-w WARMUP]"
    printf '%s\n' "  -f, --file FILE       sample file (default: samples/benchmark.txt)"
    printf '%s\n' "  -p, --pattern STRING  literal search string (default: BENCHMARK_NEEDLE_7F3A9C)"
    printf '%s\n' "  -r, --rounds N        measured rounds (default: 7)"
    printf '%s\n' "  -w, --warmup N        warmup rounds (default: 2)"
}
is_uint() {
    case "$1" in ''|*[!0-9]*) return 1;; esac
    return 0
}
while [ "$#" -gt 0 ]; do
    case "$1" in
        -f|--file)
            [ "$#" -ge 2 ] || { echo "Missing value for $1" >&2; exit 2; }
            SAMPLE=$2
            shift 2
            ;;
        -p|--pattern)
            [ "$#" -ge 2 ] || { echo "Missing value for $1" >&2; exit 2; }
            PATTERN=$2
            shift 2
            ;;
        -r|--rounds)
            [ "$#" -ge 2 ] || { echo "Missing value for $1" >&2; exit 2; }
            ROUNDS=$2
            shift 2
            ;;
        -w|--warmup)
            [ "$#" -ge 2 ] || { echo "Missing value for $1" >&2; exit 2; }
            WARMUP=$2
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done
if ! is_uint "$ROUNDS" || [ "$ROUNDS" -lt 1 ]; then
    echo "ROUNDS must be an integer >= 1" >&2
    exit 2
fi
if ! is_uint "$WARMUP"; then
    echo "WARMUP must be an integer >= 0" >&2
    exit 2
fi
if [ ! -f "$SAMPLE" ]; then
    echo "Sample file not found: $SAMPLE" >&2
    exit 2
fi
if [ -z "$PATTERN" ]; then
    echo "Pattern must not be empty." >&2
    exit 2
fi
if ! command -v "$NATIVE" >/dev/null 2>&1; then
    echo "Native grep not found: $NATIVE" >&2
    exit 2
fi
NATIVE=$(command -v "$NATIVE")
if [ -n "${GREP_TOOL:-}" ]; then
    TOOL=$GREP_TOOL
    if [ ! -x "$TOOL" ]; then
        echo "GREP_TOOL is not executable: $TOOL" >&2
        exit 2
    fi
else
    TOOL="$ROOT/grep"
    if [ ! -x "$TOOL" ] || [ "$ROOT/grep.cpp" -nt "$TOOL" ]; then
        CXX=${CXX:-g++}
        if ! command -v "$CXX" >/dev/null 2>&1; then
            echo "C++ compiler not found: $CXX" >&2
            exit 2
        fi
        echo "Building $TOOL from grep.cpp ..."
        "$CXX" -std=c++17 -O3 -DNDEBUG -Wall -Wextra -Wpedantic -Wconversion -Wsign-conversion -o "$TOOL" "$ROOT/grep.cpp" || { echo "Build failed." >&2; exit 2; }
    fi
fi
case "$(date +%s%N)" in
    ''|*[!0-9]*)
        echo "date +%s%N is not supported; GNU date is required." >&2
        exit 2
        ;;
esac
WORK=$(mktemp -d "${TMPDIR:-/tmp}/grep-bench.XXXXXX") || exit 2
trap 'rm -rf -- "$WORK"' EXIT HUP INT TERM
DATA="$WORK/times.txt"
: > "$DATA"
LAST_OUT=""
NATIVE_NS=0
TOOL_NS=0
PARALLEL_NS=0
MATCH_LINES=0
PAIR_RC=0
run_worker() {
    ready=$1
    gate=$2
    stdout_file=$3
    stderr_file=$4
    rc_file=$5
    end_file=$6
    shift 6
    : > "$ready" || exit 2
    if ! IFS= read -r _ < "$gate"; then
        exit 2
    fi
    "$@" > "$stdout_file" 2> "$stderr_file"
    command_rc=$?
    end_ns=$(date +%s%N)
    printf '%s\n' "$command_rc" > "$rc_file"
    printf '%s\n' "$end_ns" > "$end_file"
    exit 0
}
format_ms() {
    printf '%d.%03d' "$(( $1 / 1000000 ))" "$(( ($1 % 1000000) / 1000 ))"
}
run_pair() {
    label=$1
    index=$2
    dir="$WORK/$label-$index"
    mkdir "$dir" || return 2
    native_gate="$dir/native.gate"
    tool_gate="$dir/tool.gate"
    mkfifo "$native_gate" "$tool_gate" || return 2
    run_worker "$dir/native.ready" "$native_gate" "$dir/native.out" "$dir/native.err" "$dir/native.rc" "$dir/native.end" "$NATIVE" -F -- "$PATTERN" "$SAMPLE" &
    native_pid=$!
    run_worker "$dir/tool.ready" "$tool_gate" "$dir/tool.out" "$dir/tool.err" "$dir/tool.rc" "$dir/tool.end" "$TOOL" "$SAMPLE" "$PATTERN" &
    tool_pid=$!
    waits=0
    while [ ! -f "$dir/native.ready" ] || [ ! -f "$dir/tool.ready" ]; do
        waits=$((waits+1))
        if [ "$waits" -ge 500 ]; then
            echo "Workers did not become ready." >&2
            kill "$native_pid" "$tool_pid" 2>/dev/null
            wait "$native_pid" 2>/dev/null
            wait "$tool_pid" 2>/dev/null
            return 2
        fi
        sleep 0.01
    done
    start_ns=$(date +%s%N)
    printf '\n' > "$native_gate"
    printf '\n' > "$tool_gate"
    wait "$native_pid" || { echo "Native worker failed." >&2; return 2; }
    wait "$tool_pid" || { echo "Tool worker failed." >&2; return 2; }
    if [ ! -s "$dir/native.end" ] || [ ! -s "$dir/tool.end" ] || [ ! -s "$dir/native.rc" ] || [ ! -s "$dir/tool.rc" ]; then
        echo "Missing worker result files." >&2
        return 2
    fi
    native_end=$(cat "$dir/native.end")
    tool_end=$(cat "$dir/tool.end")
    native_rc=$(cat "$dir/native.rc")
    tool_rc=$(cat "$dir/tool.rc")
    if [ -s "$dir/native.err" ] || [ -s "$dir/tool.err" ]; then
        echo "Search process wrote to stderr." >&2
        cat "$dir/native.err" "$dir/tool.err" >&2
        return 2
    fi
    if [ "$native_rc" != "$tool_rc" ]; then
        echo "Exit code mismatch: grep=$native_rc grep-tool=$tool_rc" >&2
        return 2
    fi
    case "$native_rc" in 0|1) ;; *) echo "Unexpected exit code: $native_rc" >&2; return 2;; esac
    if ! cmp -s "$dir/native.out" "$dir/tool.out"; then
        echo "Output mismatch: grep and grep-tool stdout differ." >&2
        return 2
    fi
    if [ "$native_end" -ge "$tool_end" ]; then
        parallel_ns=$((native_end-start_ns))
    else
        parallel_ns=$((tool_end-start_ns))
    fi
    NATIVE_NS=$((native_end-start_ns))
    TOOL_NS=$((tool_end-start_ns))
    PARALLEL_NS=$parallel_ns
    MATCH_LINES=$(awk 'END { print NR }' "$dir/native.out")
    PAIR_RC=$native_rc
    LAST_OUT="$dir/native.out"
    return 0
}
print_summary() {
    awk -v column="$2" -v label="$1" '
        {values[NR]=$column; total+=$column}
        END {
            count=NR
            for (i=1; i<=count; i++) {
                for (j=i+1; j<=count; j++) {
                    if (values[j]<values[i]) {
                        swap=values[i]
                        values[i]=values[j]
                        values[j]=swap
                    }
                }
            }
            if (count%2==1) median=values[(count+1)/2]
            else median=(values[count/2]+values[count/2+1])/2
            printf "%-10s %12.3f %12.3f %12.3f\n", label, total/count/1000000, median/1000000, values[1]/1000000
        }
    ' "$DATA"
}
echo "Linux parallel literal search benchmark"
echo "sample: $SAMPLE ($(wc -c < "$SAMPLE" | tr -d ' ') bytes)"
echo "pattern: $PATTERN"
echo "rounds: $ROUNDS measured + $WARMUP warmup; each round starts grep and grep-tool together"
warmup_index=1
while [ "$warmup_index" -le "$WARMUP" ]; do
    run_pair warmup "$warmup_index" || exit 2
    echo "warmup $warmup_index/$WARMUP: grep=$(format_ms "$NATIVE_NS") ms  grep-tool=$(format_ms "$TOOL_NS") ms  parallel=$(format_ms "$PARALLEL_NS") ms  matches=$MATCH_LINES"
    warmup_index=$((warmup_index+1))
done
round_index=1
while [ "$round_index" -le "$ROUNDS" ]; do
    run_pair round "$round_index" || exit 2
    printf '%s %s %s\n' "$NATIVE_NS" "$TOOL_NS" "$PARALLEL_NS" >> "$DATA"
    echo "round $round_index/$ROUNDS: grep=$(format_ms "$NATIVE_NS") ms  grep-tool=$(format_ms "$TOOL_NS") ms  parallel=$(format_ms "$PARALLEL_NS") ms  matches=$MATCH_LINES"
    round_index=$((round_index+1))
done
echo ""
echo "Summary (ms, $ROUNDS measured rounds; warmups excluded):"
printf '%-10s %12s %12s %12s\n' "series" "mean" "median" "min"
print_summary "grep" 1
print_summary "grep-tool" 2
print_summary "parallel" 3
if command -v sha256sum >/dev/null 2>&1; then
    checksum=$(sha256sum "$LAST_OUT" | awk '{ print $1 }')
    echo "Output check: PASS (byte-identical stdout, $MATCH_LINES matching lines, SHA-256 $checksum)"
else
    echo "Output check: PASS (byte-identical stdout, $MATCH_LINES matching lines)"
fi
exit 0
