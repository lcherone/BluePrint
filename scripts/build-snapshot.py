"""Capture and publish Blueprint's local signed candidate."""

from contextlib import contextmanager
import ctypes
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import plistlib
import stat
import subprocess
import sys
import tempfile


BUILD_SCRIPTS = {
    "build.sh", "build-snapshot.py", "build-install-main.swift", "install.sh",
    "restart-update.sh",
}
REQUIRED_FILES = {
    "Package.swift", "engine/Cargo.toml", "engine/Cargo.lock",
    "Sources/Blueprint/BuildAndInstall.swift", "Resources/Blueprint.icns",
    "Resources/BlueprintMark.png", "Resources/ProductImprovement.md",
} | {f"scripts/{name}" for name in BUILD_SCRIPTS}
REQUIRED_DIRECTORIES = {"Sources/Blueprint", "Resources/Skills", "engine/src"}
DIRECTORY_FLAGS = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
DIST_NAME = "dist"
APP_NAME = "Blueprint.app"
LAST_LEGACY_BUILD = 16
BUILD_COUNTER = ".blueprint-build-number"


class BuildError(Exception):
    """A local candidate could not be built or published safely."""


def is_input(parent, name):
    """Select build inputs without relying on Git or reading generated output."""
    if name in {".DS_Store", ".git"}:
        return False
    if parent == Path("."):
        return name in {"Package.swift", "Sources", "Resources", "engine", "scripts"}
    if parent == Path("Sources"):
        return name == "Blueprint"
    if parent == Path("engine"):
        return name != "target"
    if parent == Path("scripts"):
        return name in BUILD_SCRIPTS
    return True


def file_stamp(info):
    """Identify changes or replacement while an open file is being read."""
    return (info.st_dev, info.st_ino, info.st_mode, info.st_size,
            info.st_mtime_ns, info.st_ctime_ns)


def inventory(root, copy_to=None):
    """Hash paths, file bytes and permission modes, optionally copying their bytes."""
    entries = {}

    def walk(directory, parent):
        """Visit children relative to a directory descriptor without following links."""
        for name in sorted(os.listdir(directory)):
            if not is_input(parent, name):
                continue
            relative = parent / name
            output = copy_to / relative if copy_to is not None else None
            try:
                info = os.stat(name, dir_fd=directory, follow_symlinks=False)
                mode = stat.S_IMODE(info.st_mode)
                if stat.S_ISDIR(info.st_mode):
                    child = os.open(name, DIRECTORY_FLAGS, dir_fd=directory)
                    try:
                        if output is not None:
                            output.mkdir()
                        walk(child, relative)
                        if output is not None:
                            output.chmod(mode)
                    finally:
                        os.close(child)
                    entries[relative.as_posix()] = ["directory", mode]
                elif stat.S_ISREG(info.st_mode):
                    flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK
                    digest = hashlib.sha256()
                    fd = os.open(name, flags, dir_fd=directory)
                    with os.fdopen(fd, "rb") as source:
                        if file_stamp(info) != file_stamp(os.fstat(source.fileno())):
                            raise BuildError(f"Input changed while opening {relative}.")
                        if output is not None:
                            with output.open("xb") as destination:
                                for block in iter(lambda: source.read(1024 * 1024), b""):
                                    digest.update(block)
                                    destination.write(block)
                            output.chmod(mode)
                        else:
                            for block in iter(lambda: source.read(1024 * 1024), b""):
                                digest.update(block)
                        if file_stamp(info) != file_stamp(os.fstat(source.fileno())):
                            raise BuildError(f"Input changed while reading {relative}.")
                    entries[relative.as_posix()] = ["file", mode, digest.hexdigest()]
                else:
                    raise BuildError(f"Input must be a regular file or direct directory: {relative}.")
            except OSError as error:
                raise BuildError(f"Cannot read or copy input {relative}: {error}.") from error

    directory = os.open(root, DIRECTORY_FLAGS)
    try:
        walk(directory, Path("."))
    finally:
        os.close(directory)
    for path in sorted(REQUIRED_FILES | REQUIRED_DIRECTORIES):
        kind = "file" if path in REQUIRED_FILES else "directory"
        if entries.get(path, [None])[0] != kind:
            raise BuildError(f"Required build input is missing or invalid: {path}.")
    return entries


def fingerprint(entries):
    """Hash a stable encoding of the complete manifest."""
    return hashlib.sha256(json.dumps(entries, sort_keys=True).encode("ascii")).hexdigest()


def drift_details(reference, *observations):
    """Summarize changed input paths without including contents or unbounded output."""
    changed = set()
    for observed in observations:
        changed.update(path for path in reference.keys() | observed.keys()
                       if reference.get(path) != observed.get(path))
    if not changed:
        return ""
    paths = ", ".join(ascii(path) for path in sorted(changed)[:8])
    remaining = len(changed) - 8
    if remaining > 0:
        paths += f" (and {remaining} more)"
    return f" Changed inputs: {paths}."


def capture(root, snapshot):
    """Require matching live inventories on both sides of the isolated copy."""
    try:
        before = inventory(root)
        snapshot.mkdir()
        copied = inventory(root, copy_to=snapshot)
        staged = inventory(snapshot)
        after = inventory(root)
    except (BuildError, OSError) as error:
        raise BuildError(f"Source capture failed: {error} Start a fresh build.") from error
    if before != staged or copied != staged or staged != after:
        raise BuildError("Source drift during capture. Start a fresh build "
                         f"(before {fingerprint(before)}, copied {fingerprint(copied)}, "
                         f"snapshot {fingerprint(staged)}, "
                         f"live {fingerprint(after)})."
                         + drift_details(staged, before, copied, after))
    return fingerprint(staged)


def validate_cargo(snapshot):
    """Resolve Cargo inputs and reject local packages or targets outside the copy."""
    architecture = platform.machine()
    target = {"arm64": "aarch64-apple-darwin", "x86_64": "x86_64-apple-darwin"}.get(architecture)
    if target is None:
        raise BuildError(f"Unsupported macOS build architecture: {architecture}.")
    output = subprocess.check_output(
        ["cargo", "metadata", "--manifest-path", "engine/Cargo.toml",
         "--locked", "--format-version", "1", "--filter-platform", target],
        cwd=snapshot,
    )
    for package in json.loads(output)["packages"]:
        if package["source"] is not None:
            continue
        paths = [package["manifest_path"]] + [item["src_path"] for item in package["targets"]]
        for path in paths:
            if snapshot not in Path(path).resolve(strict=True).parents:
                raise BuildError(f"Cargo input is outside the source snapshot: {path}.")


def reject_cargo_config(root):
    """Reject project Cargo overrides whose path inputs cannot be isolated here."""
    for directory in (root / "engine", root, *root.parents):
        config_dir = directory / ".cargo"
        if config_dir.is_symlink():
            raise BuildError(f"Cannot isolate Cargo configuration directory: {config_dir}.")
        for name in ("config", "config.toml"):
            config = config_dir / name
            if os.path.lexists(config):
                raise BuildError(f"Cannot isolate Cargo configuration: {config}.")


def assert_destination(dist, destination):
    """Refuse redirected destinations and a development copy in use."""
    if dist.is_symlink() or not dist.is_dir():
        raise BuildError(f"Candidate directory is missing or redirected: {dist}.")
    if destination.is_symlink() or (destination.exists() and not destination.is_dir()):
        raise BuildError(f"Refusing to replace an unexpected destination: {destination}.")
    executable = destination / "Contents/MacOS/Blueprint"
    if not executable.is_file():
        return
    inspection = subprocess.run(
        ["/usr/sbin/lsof", "-t", "-a", "-d", "txt", "--", str(executable)],
        stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
    )
    if inspection.returncode == 0:
        raise BuildError("The development bundle is running. Quit that copy before publishing.")
    if inspection.returncode != 1 or inspection.stderr.strip():
        raise BuildError(f"Cannot verify that the development bundle is idle at {executable} "
                         f"(lsof status {inspection.returncode}). Resolve the inspection error and retry.")


def bundle_info(app):
    """Load the candidate's build metadata from its bundle."""
    with (app / "Contents/Info.plist").open("rb") as info:
        return plistlib.load(info)


def replace(staged, destination):
    """Commit with one macOS rename, preserving either bundle on a failed rename."""
    rename = ctypes.CDLL(None, use_errno=True).renameatx_np
    rename.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint]
    rename.restype = ctypes.c_int
    # macOS AT_FDCWD, RENAME_SWAP and RENAME_EXCL from the SDK headers.
    at_fdcwd = -2
    flags = 0x02 if destination.exists() else 0x04
    if rename(at_fdcwd, os.fsencode(staged), at_fdcwd, os.fsencode(destination), flags) != 0:
        raise OSError(ctypes.get_errno(), "Atomic candidate publication failed", str(destination))


def publish(root, snapshot, staged, expected):
    """Recheck the signed candidate and both source manifests under the publisher lock."""
    dist = root / DIST_NAME
    destination = dist / APP_NAME
    assert_destination(dist, destination)
    info = bundle_info(staged)
    if (info.get("CFBundleIdentifier") != "local.blueprint.desktop" or
            info.get("BlueprintSourceFingerprint") != expected):
        raise BuildError("Staged candidate identity or source fingerprint does not match.")
    sign_and_publish(root, staged, destination,
                     recheck=lambda: recheck_sources(root, snapshot, expected))


def recheck_sources(root, snapshot, expected):
    """Reject source drift before replacing the current candidate."""
    try:
        reject_cargo_config(root)
        frozen_entries = inventory(snapshot)
        live_entries = inventory(root)
        frozen = fingerprint(frozen_entries)
        live = fingerprint(live_entries)
    except (BuildError, OSError) as error:
        raise BuildError(f"Source recheck failed before publication: {error} Start a fresh build.") from error
    if frozen != expected or live != expected:
        raise BuildError(f"Source drift before publication. Start a fresh build "
                         f"(expected {expected}, snapshot {frozen}, live {live})."
                         + drift_details(frozen_entries, live_entries))


@contextmanager
def publisher_lock(dist):
    """Serialize numbering, publication and installer snapshots."""
    lock = os.open(dist / ".blueprint-publish.lock",
                   os.O_RDONLY | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK, 0o600)
    try:
        if not stat.S_ISREG(os.fstat(lock).st_mode):
            raise BuildError("Candidate publication lock must be a regular file.")
        # lockf locks the inherited open file description until we close it.
        subprocess.run(["/usr/bin/lockf", "-t", "30", str(lock)],
                       pass_fds=(lock,), check=True)
        yield
    finally:
        os.close(lock)


def issued_build(app):
    """Read the numeric build from an existing Blueprint bundle, if available."""
    try:
        info = bundle_info(app)
    except FileNotFoundError:
        return 0
    if info.get("CFBundleIdentifier") != "local.blueprint.desktop":
        return 0
    version = info.get("CFBundleVersion")
    return int(version) if isinstance(version, str) and re.fullmatch(r"[0-9]+", version) else 0


def sign_and_publish(root, staged, destination, recheck=None):
    """Assign and persist a build number under the publisher lock before exposure."""
    dist = root / DIST_NAME
    counter = root / BUILD_COUNTER
    previous = LAST_LEGACY_BUILD
    try:
        fd = os.open(counter, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except FileNotFoundError:
        pass
    else:
        with os.fdopen(fd, "r", encoding="ascii") as file:
            if not stat.S_ISREG(os.fstat(file.fileno()).st_mode):
                raise BuildError(f"{counter} must be a regular file.")
            value = file.read(64)
            if not re.fullmatch(r"[1-9][0-9]*\n", value):
                raise BuildError(f"Invalid build counter: {counter}. Restore its last issued value.")
            previous = max(previous, int(value))
    existing = [dist / APP_NAME, Path("/Applications") / APP_NAME]
    existing.extend(dist.glob(f"notarized-*/{APP_NAME}"))
    number = max(previous, *(issued_build(app) for app in existing)) + 1

    plist = staged / "Contents/Info.plist"
    subprocess.run(["/usr/bin/plutil", "-insert", "CFBundleVersion", "-string",
                    str(number), str(plist)], check=True)
    subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", str(staged)], check=True)
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(staged)], check=True)
    info = bundle_info(staged)
    if recheck is not None:
        recheck()

    with tempfile.TemporaryDirectory(prefix=".blueprint-number.", dir=root) as folder:
        pending = Path(folder) / "number"
        with pending.open("w", encoding="ascii") as file:
            file.write(f"{number}\n")
            file.flush()
            os.fsync(file.fileno())
        os.replace(pending, counter)
    # Persist the reservation before exposing the signed bundle. A failed rename may leave a gap.
    if destination == dist / APP_NAME:
        assert_destination(dist, destination)
    elif os.path.lexists(destination):
        raise BuildError(f"Release destination changed during the build: {destination}.")
    replace(staged, destination)
    print(f'Blueprint {info["CFBundleShortVersionString"]} build {info["CFBundleVersion"]} '
          f'({info["BlueprintBuildDate"]})', end="")
    if expected := info.get("BlueprintSourceFingerprint"):
        print(f", source SHA-256 {expected}", end="")
    print()
    print(destination)


def build(root):
    """Compile frozen inputs, then lock for numbering, bundle signing and publication."""
    reject_cargo_config(root)
    dist = root / DIST_NAME
    dist.mkdir(exist_ok=True)
    assert_destination(dist, dist / APP_NAME)
    with tempfile.TemporaryDirectory(prefix="blueprint-source-") as work_name:
        work = Path(work_name).resolve()
        if root in work.parents:
            raise BuildError("The snapshot temporary directory must be outside the source checkout.")
        snapshot = work / "source"
        expected = capture(root, snapshot)
        print(f"Verified source snapshot SHA-256 {expected}", flush=True)
        reject_cargo_config(snapshot)
        validate_cargo(snapshot)
        # Staging beside the destination ensures its atomic rename stays on one volume.
        with tempfile.TemporaryDirectory(prefix=".blueprint-build.", dir=dist) as stage_name:
            staged = Path(stage_name) / APP_NAME
            subprocess.run(
                ["/bin/bash", "scripts/build.sh", "--snapshot-worker",
                 str(staged), str(work / "build"), expected],
                cwd=snapshot, check=True,
            )
            with publisher_lock(dist):
                publish(root, snapshot, staged, expected)


if __name__ == "__main__":
    try:
        root = Path(sys.argv[1]).resolve()
        if len(sys.argv) == 2:
            build(root)
        elif len(sys.argv) == 5 and sys.argv[2] == "--publish-release":
            with publisher_lock(root / DIST_NAME):
                sign_and_publish(root, Path(sys.argv[3]), Path(sys.argv[4]))
        else:
            raise BuildError("Unexpected packaging arguments.")
    except (BuildError, OSError, subprocess.CalledProcessError, KeyError, ValueError) as error:
        sys.exit(f"Blueprint build: {error}")
