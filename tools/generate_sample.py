#!/usr/bin/env python3
import argparse
import random
from pathlib import Path

SEED = 20261218
PATTERN = "BENCHMARK_NEEDLE_7F3A9C"
WORDS = "alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi omicron pi rho sigma tau upsilon phi chi psi omega".split()


def main():
    default_output = Path(__file__).resolve().parent.parent / "samples" / "benchmark.txt"
    parser = argparse.ArgumentParser(description="Generate the deterministic grep-tool benchmark sample.")
    parser.add_argument("--output", type=Path, default=default_output, help="output path (default: samples/benchmark.txt)")
    parser.add_argument("--size-mib", type=int, default=32, help="minimum file size in MiB (default: 32)")
    args = parser.parse_args()
    if args.size_mib < 1:
        parser.error("--size-mib must be at least 1")
    rng = random.Random(SEED)
    target = args.size_mib * 1024 * 1024
    total = 0
    lines = 0
    matches = 0
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("w", encoding="ascii", newline="\n") as output:
        while total < target:
            lines += 1
            row = f"line {lines:08d}: " + " ".join(rng.choice(WORDS) for _ in range(14))
            if lines % 997 == 0:
                row += f" {PATTERN} payload"
                matches += 1
            row += "\n"
            output.write(row)
            total += len(row)
    print(f"wrote={args.output}")
    print(f"bytes={total} lines={lines} matches={matches} pattern={PATTERN}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
