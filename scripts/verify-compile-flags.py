#!/usr/bin/env python3
"""Ensure every compile unit targets Silvermont and never host/native AVX."""
import json
import sys

REQUIRED = ("-march=silvermont", "-mtune=silvermont")
FORBIDDEN = (
    "-march=native",
    "-mtune=native",
    "-mavx",
    "-mavx2",
    "-mavx512",
    "-mfma",
)


def command_of(entry):
    if "command" in entry:
        return entry["command"]
    return " ".join(entry.get("arguments", []))


def main():
    if len(sys.argv) != 2:
        print("usage: verify-compile-flags.py <compile_commands.json>", file=sys.stderr)
        return 2
    with open(sys.argv[1], encoding="utf-8") as f:
        entries = json.load(f)
    if not entries:
        print("ERROR: compile_commands.json is empty", file=sys.stderr)
        return 1

    missing = []
    forbidden = []
    for entry in entries:
        cmd = command_of(entry)
        if not cmd:
            continue
        if any(flag not in cmd for flag in REQUIRED):
            missing.append((entry.get("file", "?"), cmd))
        if any(flag in cmd for flag in FORBIDDEN):
            forbidden.append((entry.get("file", "?"), cmd))

    print(f"Compile commands checked: {len(entries)}")
    print(f"Commands missing {' '.join(REQUIRED)}: {len(missing)}")
    print(f"Commands containing forbidden native/AVX flags: {len(forbidden)}")
    print()
    print("Sample command:")
    print(command_of(entries[0]))

    if missing:
        print("\nFirst commands missing Silvermont flags:", file=sys.stderr)
        for path, cmd in missing[:5]:
            print(f"  {path}\n    {cmd}", file=sys.stderr)
    if forbidden:
        print("\nFirst commands with forbidden flags:", file=sys.stderr)
        for path, cmd in forbidden[:5]:
            print(f"  {path}\n    {cmd}", file=sys.stderr)
    if missing or forbidden:
        return 1

    print("\nOK: every compile unit uses -march=silvermont/-mtune=silvermont")
    print("OK: no -march=native, -mtune=native, -mavx, -mavx2 or -mfma")
    return 0


if __name__ == "__main__":
    sys.exit(main())
