"""Resolve CI versions and verify Android package metadata."""
import argparse
import os
from pathlib import Path
import re
import subprocess

SEMVER = r"(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)"
SOURCE_VERSION = re.compile(
    rf"(?P<core>{SEMVER})(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?"
    r"(?:\+(?P<legacy>[1-9]\d*))?"
)


def resolve(source, ref, run_id, run_number, attempt, lane):
    match = SOURCE_VERSION.fullmatch(source)
    if not match:
        raise ValueError(f"Invalid application version: {source!r}")
    core = match["core"]
    if max(map(int, core.split("."))) > 65535:
        raise ValueError("Version component exceeds the Windows resource limit")
    if ref.startswith("refs/tags/v") and ref != f"refs/tags/v{core}":
        raise ValueError(f"Stable tag must be v{core}, got {ref.rsplit('/', 1)[-1]}")
    if run_id < 1 or run_number < 1 or not 1 <= attempt <= 99:
        raise ValueError("Expected positive GitHub run IDs and an attempt from 1 to 99")
    # Separate the two workflow sequences while giving reruns distinct codes.
    number = 1000 + (2 * run_number + lane) * 100 + attempt
    if number >= 99_990_000 or number <= int(match["legacy"] or 0):
        raise ValueError("CI build number is outside the supported platform range")
    return {
        "attempt": attempt,
        "name": core,
        "number": number,
        "macos_number": f"{number // 10000 + 1}.{number // 100 % 100}.{number % 100}",
        "windows_number": f"{core}.{number % 65536}",
        "label": f"{core}+{number}.gh.{run_id}.{attempt}",
    }


def emit(args):
    lines = re.findall(r"^version:[ \t]*(\S+)[ \t]*$", args.pubspec.read_text(encoding="utf-8"), re.M)
    if len(lines) != 1:
        raise ValueError("Expected one top-level version in the application pubspec")
    values = resolve(
        lines[0],
        args.ref or os.environ["GITHUB_REF"],
        int(os.environ["GITHUB_RUN_ID"]),
        int(os.environ["GITHUB_RUN_NUMBER"]),
        int(os.environ["GITHUB_RUN_ATTEMPT"]),
        args.lane,
    )
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
        output.writelines(f"{key}={value}\n" for key, value in values.items())
    print(f"Revline build {values['label']}")


def verify_apk(args):
    badging = subprocess.check_output([args.aapt, "dump", "badging", args.apk], text=True)
    package = next((line for line in badging.splitlines() if line.startswith("package: ")), "")
    actual_name = re.search(r"\bversionName='([^']*)'", package)
    actual_number = re.search(r"\bversionCode='([^']*)'", package)
    if not actual_name or not actual_number or (
        actual_name[1], actual_number[1]
    ) != (args.name, args.number):
        raise ValueError(f"Expected APK version {args.name}+{args.number}; found {package!r}")
    print(f"Verified APK version {args.name}+{args.number}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(required=True)
    generate = commands.add_parser("emit")
    generate.add_argument("--pubspec", type=Path, default=Path("app/pubspec.yaml"))
    generate.add_argument("--ref")
    generate.add_argument("--lane", type=int, choices=(0, 1), required=True)
    generate.set_defaults(action=emit)
    apk = commands.add_parser("verify-apk")
    apk.add_argument("aapt")
    apk.add_argument("apk")
    apk.add_argument("name")
    apk.add_argument("number")
    apk.set_defaults(action=verify_apk)
    args = parser.parse_args()
    try:
        args.action(args)
    except (KeyError, OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
