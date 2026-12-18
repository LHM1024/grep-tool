#!/usr/bin/env python3
import contextlib
import shutil
import subprocess
import sys
import uuid
from pathlib import Path


def expect(executable, args, exit_code, stdout=b"", stderr_contains=None):
    result = subprocess.run(
        [str(executable), *[str(arg) for arg in args]],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )
    context = f"args={args!r}, exit={result.returncode}, stdout={result.stdout!r}, stderr={result.stderr!r}"
    if result.returncode != exit_code:
        raise AssertionError(f"expected exit {exit_code}; {context}")
    if result.stdout != stdout:
        raise AssertionError(f"expected stdout {stdout!r}; {context}")
    if stderr_contains is None:
        if result.stderr:
            raise AssertionError(f"expected empty stderr; {context}")
    elif stderr_contains not in result.stderr:
        raise AssertionError(f"expected stderr to contain {stderr_contains!r}; {context}")


@contextlib.contextmanager
def temporary_directory(parent):
    directory = parent / f"grep-tool-{uuid.uuid4().hex}"
    directory.mkdir()
    try:
        yield directory
    finally:
        shutil.rmtree(directory, ignore_errors=True)


def main():
    if len(sys.argv) != 2:
        print(f"Usage: {Path(sys.argv[0]).name} <path-to-grep>", file=sys.stderr)
        return 2
    executable = Path(sys.argv[1]).resolve()
    if not executable.is_file():
        print(f"Executable not found: {executable}", file=sys.stderr)
        return 2
    with temporary_directory(Path(__file__).resolve().parent) as root:
        sample = root / "sample.txt"
        sample.write_bytes(b"apple pie\nbanana\npineapple\ncherry\n")
        expect(executable, [sample, "apple"], 0, b"apple pie\npineapple\n")
        expect(executable, [sample, "APPLE"], 1)
        expect(executable, [sample, "banana"], 0, b"banana\n")
        expect(executable, [sample, "missing"], 1)

        literal = root / "literal.txt"
        literal.write_bytes(b"a.c\naXc\n(a)\na*\n-v flag\n")
        expect(executable, [literal, "a.c"], 0, b"a.c\n")
        expect(executable, [literal, "(a)"], 0, b"(a)\n")
        expect(executable, [literal, "-v"], 0, b"-v flag\n")

        crlf = root / "crlf.txt"
        crlf.write_bytes(b"alpha\r\nbeta\r\nalphabet\r\n")
        expect(executable, [crlf, "alpha"], 0, b"alpha\r\nalphabet\r\n")

        tail = root / "tail.txt"
        tail.write_bytes(b"one\ntwo")
        expect(executable, [tail, "two"], 0, b"two\n")

        empty_lines = root / "empty-lines.txt"
        empty_lines.write_bytes(b"\nfoo\n\n")
        expect(executable, [empty_lines, ""], 0, b"\nfoo\n\n")

        empty_file = root / "empty.txt"
        empty_file.write_bytes(b"")
        expect(executable, [empty_file, ""], 1)

        binary = root / "binary.txt"
        binary.write_bytes(b"abc\x00def\nabc\nxyz\n")
        expect(executable, [binary, "abc"], 0, b"abc\x00def\nabc\n")

        spaces = root / "spaces.txt"
        spaces.write_bytes(b"hello world\nhelloworld\n")
        expect(executable, [spaces, "hello world"], 0, b"hello world\n")

        unicode_file = root / "中文 文件.txt"
        unicode_file.write_bytes("第一行\n你好🙂世界\nend\n".encode("utf-8"))
        expect(executable, [unicode_file, "你好🙂"], 0, "你好🙂世界\n".encode("utf-8"))

        long_line = root / "long.txt"
        long_line.write_bytes(b"prefix\n" + b"x" * 300000 + b"needle\n")
        expect(executable, [long_line, "needle"], 0, b"x" * 300000 + b"needle\n")

        expect(executable, [], 2, stderr_contains=b"Usage:")
        expect(executable, [sample], 2, stderr_contains=b"Usage:")
        expect(executable, [sample, "apple", "extra"], 2, stderr_contains=b"Usage:")
        expect(executable, [root / "missing.txt", "x"], 2, stderr_contains=b"cannot open")
        expect(executable, [root, "x"], 2, stderr_contains=b"grep:")
        expect(executable, [unicode_file, "不存在"], 1)
    print("All grep CLI tests passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
