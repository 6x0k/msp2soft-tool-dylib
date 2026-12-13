#!/usr/bin/env python3
"""
Add an LC_LOAD_DYLIB command to a Mach-O executable.

Portable replacement for `insert_dylib` / `optool` (which are unmaintained and
x86_64-only). Works on macOS, Linux and Windows as long as `lief` is installed:

    python3 -m pip install lief

Usage:
    add-load-command.py <macho> <install-name>

Example:
    add-load-command.py Payload/MSP2.app/MSP2 \
        @executable_path/Frameworks/XbTweak.dylib

The existing code signature becomes invalid; re-sign afterwards, e.g.:
    ldid -S Payload/MSP2.app/MSP2
"""

from __future__ import annotations

import sys


def usage() -> int:
    print("usage: add-load-command.py <macho> <install-name>", file=sys.stderr)
    return 2


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        return usage()

    target, install_name = argv[1], argv[2]

    try:
        import lief  # type: ignore
    except Exception:
        print(
            "error: the python module 'lief' is required\n"
            "       python3 -m pip install lief",
            file=sys.stderr,
        )
        return 3

    try:
        fat = lief.MachO.parse(target)
    except Exception as exc:  # noqa: BLE001
        print(f"error: cannot parse {target}: {exc}", file=sys.stderr)
        return 4

    if fat is None:
        print(f"error: {target} is not a Mach-O file", file=sys.stderr)
        return 4

    try:
        slice_count = len(fat)  # type: ignore[arg-type]
    except TypeError:
        slice_count = 1

    changed = 0
    for index in range(slice_count):
        try:
            binary = fat[index]  # type: ignore[index]
        except Exception:  # noqa: BLE001
            binary = fat
        if binary is None or not hasattr(binary, "add_library"):
            continue

        existing = {str(lib) for lib in getattr(binary, "libraries", [])}
        if install_name in existing:
            continue

        binary.add_library(install_name)
        changed += 1

    if changed == 0:
        print(f"'{install_name}' is already present in {target}")
        return 0

    try:
        if hasattr(fat, "write"):
            fat.write(target)  # type: ignore[union-attr]
        else:
            binary.write(target)  # type: ignore[possibly-undefined]
    except Exception as exc:  # noqa: BLE001
        print(f"error: cannot write {target}: {exc}", file=sys.stderr)
        return 5

    print(f"added '{install_name}' to {changed} slice(s) of {target}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
