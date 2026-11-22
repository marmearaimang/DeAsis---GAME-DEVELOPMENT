#!/usr/bin/env python3
"""Week 13 secrets check. Run from the project root:

    python tools/check_secrets.py

Fails (exit 1) if a tracked file looks like it contains a credential, or if a
signing/credential file is tracked by git instead of being ignored.
"""
import re
import subprocess
import sys

PATTERNS = {
    "Android keystore password": re.compile(r'keystore/(release|debug)_password="[^"]+"'),
    "Android keystore user": re.compile(r'keystore/(release|debug)_user="[^"]+"'),
    "Private key block": re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----"),
    "Google/Firebase API key": re.compile(r"AIza[0-9A-Za-z_\-]{35}"),
    "Generic secret assignment": re.compile(
        r'(?i)\b(api[_-]?key|secret|password|token)\b\s*[:=]\s*["\'][^"\']{6,}["\']'),
}
FORBIDDEN_FILES = re.compile(
    r"(^|/)(export_credentials\.cfg|\.env(\..*)?|.*\.(keystore|jks|p12|pem|key|mobileprovision))$")
SKIP_EXT = (".png", ".wav", ".ogg", ".ttf", ".apk", ".idsig", ".exe", ".pck", ".zip", ".import")


def tracked_files():
    out = subprocess.run(["git", "ls-files"], capture_output=True, text=True, check=True)
    return [f for f in out.stdout.splitlines() if f]


def main() -> int:
    problems = []
    for path in tracked_files():
        if FORBIDDEN_FILES.search(path):
            problems.append(f"{path}: credential file is tracked by git")
            continue
        if path.endswith(SKIP_EXT) or path == "tools/check_secrets.py":
            continue
        try:
            text = open(path, encoding="utf-8", errors="ignore").read()
        except OSError:
            continue
        for label, rx in PATTERNS.items():
            for m in rx.finditer(text):
                line = text.count("\n", 0, m.start()) + 1
                problems.append(f"{path}:{line}: {label}")

    ignore = open(".gitignore", encoding="utf-8").read()
    for needed in ("export_credentials.cfg", "*.keystore", ".env"):
        if needed not in ignore:
            problems.append(f".gitignore: missing '{needed}'")

    if problems:
        print("SECRETS CHECK FAILED")
        for p in problems:
            print("  " + p)
        return 1
    print(f"SECRETS CHECK PASSED - {len(tracked_files())} tracked files scanned, nothing found")
    return 0


if __name__ == "__main__":
    sys.exit(main())
