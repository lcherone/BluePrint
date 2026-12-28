#!/usr/bin/env python3
"""Compile one Swift test fixture incrementally and copy its executable for an isolated run."""

import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time


def digest(path):
    """Fingerprint source and toolchain inputs by content."""
    return hashlib.sha256(path.read_bytes()).hexdigest()


def source_state(sources):
    """Record content and modification times for Swift's incremental driver."""
    return {str(source): {"hash": digest(source), "mtime": source.stat().st_mtime_ns}
            for source in sources}


def read_state(path):
    """Recover the last successful compilation record, if present."""
    try:
        state = json.loads(path.read_text())
    except (OSError, ValueError):
        return {}
    if not isinstance(state, dict) or not isinstance(state.get("sources"), dict):
        return {}
    if not all(isinstance(source, dict) for source in state["sources"].values()):
        return {}
    return state


def compile_fixture(args):
    """Reuse verified outputs, or rebuild only the Swift driver's affected compilation units."""
    started = time.monotonic()
    sources = [Path(source).resolve(strict=True) for source in args.sources]
    cache = args.cache.resolve()
    cache.parent.mkdir(parents=True, exist_ok=True)
    sdk = Path(subprocess.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip()).resolve()
    compiler = shutil.which("swiftc")
    if not compiler:
        raise RuntimeError("Swift compiler is unavailable")
    flags = ["-swift-version", "5", "-target", args.target, "-sdk", str(sdk),
             "-module-cache-path", str(args.modules.resolve()), "-j", "2",
             "-incremental", "-emit-dependencies", "-enable-incremental-file-hashing"]
    if args.library:
        flags.append("-parse-as-library")
    for define in args.define:
        flags.extend(["-D", define])
    identity = {
        "compiler": compiler,
        "version": subprocess.check_output([compiler, "--version"], text=True, stderr=subprocess.STDOUT),
        "sdk": digest(sdk / "SDKSettings.json"),
        "flags": flags,
        "environment": {name: os.environ.get(name) for name in ("DEVELOPER_DIR", "TOOLCHAINS", "SWIFT_EXEC")},
        "sources": [str(source) for source in sources],
        # Bump when incompatible changes are made to incremental output storage.
        "format": 1,
    }

    with cache.with_suffix(".lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        before = source_state(sources)
        stamp = cache / "successful.json"
        executable = cache / "fixture"
        previous = read_state(stamp)
        old_sources = previous.get("sources", {})
        compatible = (previous.get("identity") == identity and executable.is_file()
                      and previous.get("executable") == digest(executable))
        unchanged = compatible and all(old_sources.get(name, {}).get("hash") == state["hash"]
                                       for name, state in before.items())
        if unchanged:
            print(f"[{cache.name}] compiler cache hit ({time.monotonic() - started:.2f}s)", flush=True)
        else:
            # Swift relies on modification times when scheduling incremental compilation.
            # If an edit restores an earlier timestamp, force a clean build rather than reuse stale objects.
            incremental = compatible and all(
                old_sources.get(name, {}).get("hash") == state["hash"]
                or state["mtime"] > old_sources.get(name, {}).get("mtime", 0)
                for name, state in before.items()
            )
            if not incremental and cache.exists():
                shutil.rmtree(cache)
            cache.mkdir(parents=True, exist_ok=True)
            stamp.unlink(missing_ok=True)
            outputs = {"": {"swift-dependencies": str(cache / "master.swiftdeps")}}
            for index, source in enumerate(sources):
                stem = cache / f"{index}-{source.stem}"
                outputs[str(source)] = {
                    "object": str(stem.with_suffix(".o")),
                    "swift-dependencies": str(stem.with_suffix(".swiftdeps")),
                    "dependencies": str(stem.with_suffix(".d")),
                }
            output_map = cache / "outputs.json"
            output_map.write_text(json.dumps(outputs))
            print(f"[{cache.name}] {'incremental' if incremental else 'cold'} compile…", flush=True)
            subprocess.run([compiler, *flags, "-output-file-map", str(output_map),
                            *map(str, sources), "-o", str(executable)], check=True)
            if source_state(sources) != before:
                raise RuntimeError("Swift test sources changed during compilation; rerun the selected tests")
            stamp.write_text(json.dumps({"identity": identity, "sources": before, "executable": digest(executable)}))
            print(f"[{cache.name}] compiled in {time.monotonic() - started:.2f}s", flush=True)
        # Publish a new inode, preserving running copies and macOS executable-signature validation.
        with tempfile.NamedTemporaryFile(dir=args.output.parent, prefix=".fixture-", delete=False) as temporary:
            staged = Path(temporary.name)
        try:
            shutil.copy2(executable, staged)
            staged.replace(args.output)
        finally:
            staged.unlink(missing_ok=True)


def main():
    """Parse the compiler fixture description supplied by the test runner."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache", type=Path, required=True)
    parser.add_argument("--modules", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--target", required=True)
    parser.add_argument("--library", action="store_true")
    parser.add_argument("--define", action="append", default=[])
    parser.add_argument("sources", nargs="+")
    compile_fixture(parser.parse_args())


if __name__ == "__main__":
    main()
