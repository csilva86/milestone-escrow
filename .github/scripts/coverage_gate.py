"""
Coverage gate for CI (guardrail 4: tests prove the rules).

Reads an lcov file from `forge coverage --report lcov` and fails if any contract under src/
(test helpers in src/test/ excluded) is below the minimum line, branch or function coverage.

    python .github/scripts/coverage_gate.py lcov.info --min 100
"""
import argparse
import sys


def parse(text):
    files, current = {}, None
    for line in text.splitlines():
        line = line.strip()
        if line.startswith("SF:"):
            current = line[3:].replace("\\", "/")
            files[current] = {}
        elif line == "end_of_record":
            current = None
        elif current and ":" in line:
            key, value = line.split(":", 1)
            if key in ("LF", "LH", "BRF", "BRH", "FNF", "FNH"):
                files[current][key] = int(value)
    return files


def percent(hit, found):
    return 100.0 if found == 0 else 100.0 * hit / found


def check(files, minimum):
    problems, rows = [], []
    for path, s in sorted(files.items()):
        if not path.startswith("src/") or path.startswith("src/test/"):
            continue
        lines = percent(s.get("LH", 0), s.get("LF", 0))
        branches = percent(s.get("BRH", 0), s.get("BRF", 0))
        functions = percent(s.get("FNH", 0), s.get("FNF", 0))
        rows.append(f"| {path} | {lines:.1f}% | {branches:.1f}% | {functions:.1f}% |")
        for name, value in (("lines", lines), ("branches", branches), ("functions", functions)):
            if value < minimum:
                problems.append(f"{path}: {name} {value:.1f}% < {minimum}%")
    if not rows:
        problems.append("no contract under src/ in the coverage report")
    return problems, rows


def main(argv=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("lcov")
    parser.add_argument("--min", type=float, default=100.0)
    args = parser.parse_args(argv)
    with open(args.lcov, encoding="utf-8") as f:
        problems, rows = check(parse(f.read()), args.min)
    print("| Contract | Lines | Branches | Functions |")
    print("| --- | --- | --- | --- |")
    print("\n".join(rows))
    if problems:
        print("\nCoverage below the minimum:", *problems, sep="\n- ", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
