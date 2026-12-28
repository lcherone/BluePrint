#!/usr/bin/env python3
"""Exercise cache reuse and invalidation with a minimal, disposable Swift executable."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile


def verify_cache(directory, target, modules):
    """Compile, change and fail the fixture without ever accepting a stale executable."""
    source = directory / "Helper.swift"
    main = directory / "main.swift"
    cache = directory / "compiled"
    runner = Path(__file__).resolve().parents[2] / "scripts/test-compile.py"
    command = [sys.executable, str(runner), "--cache", str(cache), "--modules", modules, "--target", target]
    source.write_text("func answer() -> Int { 42 }\n")
    main.write_text("print(answer())\n")

    def compile_command(output):
        """Supply the same source inputs and an isolated output path for each invocation."""
        return [*command, "--output", str(directory / output), str(source), str(main)]

    def run(expected, mode):
        """Check the compiler decision and execute the fresh copy to verify its behavior."""
        output = "fixture"
        result = subprocess.run(compile_command(output), capture_output=True, text=True, check=True)
        assert mode in result.stdout, result.stdout
        assert subprocess.check_output([directory / output], text=True).strip() == str(expected)

    run(42, "cold compile")
    run(42, "cache hit")
    source.write_text("func answer() -> Int { 43 }\n")
    run(43, "incremental compile")

    # A changed file may have its old time restored by an editor or checkout.
    previous = source.stat()
    source.write_text("func answer() -> Int { 44 }\n")
    os.utime(source, ns=(previous.st_atime_ns, previous.st_mtime_ns))
    run(44, "cold compile")

    source.write_text("func answer() -> Int { invalid }\n")
    failure = subprocess.run(compile_command("failed"), capture_output=True, text=True)
    assert failure.returncode != 0
    assert not (directory / "failed").exists()
    assert not (cache / "successful.json").exists()
    source.write_text("func answer() -> Int { 45 }\n")
    run(45, "cold compile")

    (cache / "fixture").write_bytes(b"invalid cached executable")
    run(45, "cold compile")
    (cache / "successful.json").write_text("[]")
    run(45, "cold compile")

    # Concurrent invocations must publish one coherent cache and independent runnable copies.
    source.write_text("func answer() -> Int { 46 }\n")
    names = ("first", "second")
    processes = [subprocess.Popen(compile_command(name), stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
                 for name in names]
    for process in processes:
        stdout, stderr = process.communicate()
        assert process.returncode == 0, (stdout, stderr)
    for name in names:
        assert subprocess.check_output([directory / name], text=True).strip() == "46"


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Compiler cache verification requires Python assertions")
    with tempfile.TemporaryDirectory(prefix="blueprint-compiler-cache-") as temporary:
        verify_cache(Path(temporary), sys.argv[1], sys.argv[2])
    print("Compiler cache verified: exact reuse, incremental updates, restored timestamps, failed compiles, damaged metadata or binaries and concurrent copies")
