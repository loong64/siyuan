#!/usr/bin/env python3
"""Patch upstream app/pnpm-workspace.yaml for LoongArch64 builds."""

import argparse
from pathlib import Path
import re
import sys


def ensure_section_entries(lines, section_header, entries, is_list=False):
    """Ensure key/value or list entries exist in a top-level YAML section."""
    start = None
    for idx, line in enumerate(lines):
        if line.rstrip() == section_header:
            start = idx
            break

    if start is None:
        if lines and lines[-1].strip():
            lines.append("\n")
        lines.append(f"{section_header}\n")
        for entry in entries:
            lines.append(f"  {entry}\n")
        return lines

    end = len(lines)
    for idx in range(start + 1, len(lines)):
        line = lines[idx]
        if line.strip() and not line.startswith(" ") and not line.startswith("#"):
            end = idx
            break

    section = lines[start + 1 : end]

    if is_list:
        existing = {line.strip() for line in section}
        insert_at = end
        for entry in entries:
            if entry not in existing:
                lines.insert(insert_at, f"  {entry}\n")
                insert_at += 1
        return lines

    # Mapping section: replace existing keys or append new ones
    for key, value in entries:
        pattern = re.compile(rf"^\s*['\"]?{re.escape(key)}['\"]?\s*:")
        replaced = False
        for idx in range(start + 1, end):
            if pattern.match(lines[idx]):
                lines[idx] = f"  {key}: {value}\n"
                replaced = True
                break
        if not replaced:
            lines.insert(end, f"  {key}: {value}\n")
            end += 1
    return lines


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("workspace_yaml", type=Path)
    parser.add_argument("--electron-version", required=True)
    parser.add_argument("--electron-builder-version", default="26.15.6")
    args = parser.parse_args()

    path = args.workspace_yaml
    if not path.is_file():
        print(f"Error: {path} not found", file=sys.stderr)
        sys.exit(1)

    lines = path.read_text(encoding="utf-8").splitlines(keepends=True)

    lines = ensure_section_entries(
        lines,
        "allowBuilds:",
        [
            ("electron-winstaller", "false"),
            ("'@loongdotjs/electron-winstaller'", "false"),
        ],
        is_list=False,
    )

    eb_ver = args.electron_builder_version
    lines = ensure_section_entries(
        lines,
        "minimumReleaseAgeExclude:",
        [
            f"- electron@{args.electron_version}",
            f"- '@loongdotjs/app-builder-lib@{eb_ver}'",
            f"- '@loongdotjs/electron-builder@{eb_ver}'",
            f"- '@loongdotjs/builder-util@{eb_ver}'",
        ],
        is_list=True,
    )

    lines = ensure_section_entries(
        lines,
        "overrides:",
        [
            ("'electron'", f"'{args.electron_version}'"),
            ("'electron-builder'", f"'npm:@loongdotjs/electron-builder@{eb_ver}'"),
            ("'app-builder-lib'", f"'npm:@loongdotjs/app-builder-lib@{eb_ver}'"),
            ("'builder-util'", f"'npm:@loongdotjs/builder-util@{eb_ver}'"),
        ],
        is_list=False,
    )

    path.write_text("".join(lines), encoding="utf-8")
    print(f"Patched {path} (electron={args.electron_version}, @loongdotjs/electron-builder={eb_ver})")


if __name__ == "__main__":
    main()
