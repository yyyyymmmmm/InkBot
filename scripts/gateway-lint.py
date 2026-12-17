#!/usr/bin/env python3
"""[gateway-api] Keep Hermes gateway interface strings in ONE place (HermesKit/Gateway/).

Two rules:
1. Raw transport calls are a ratchet. `.call("domain.method")` and `rest("VERB", "/api/…")` outside
   HermesKit/Gateway/ are counted per file against scripts/gateway-lint-baseline.json. A file may only go down
   (migrate calls into the typed API); a new file or a higher count fails. Refresh the baseline only after a
   deliberate migration: `python3 scripts/gateway-lint.py --update-baseline`.
2. Migrated domains (projects.*, session.workspace.move, project_membership) may not appear as raw strings outside
   HermesKit/Gateway/ at all — feature code calls ProjectsAPI / SessionsAPI / HermesCapabilities instead.

OpenClaw's own native protocol (`App/OpenClaw`, `HermesKit/OpenClaw`) is a different gateway and is out of scope.
"""
from __future__ import annotations
import argparse, json, re, sys
from pathlib import Path

SCAN_DIRS = ["App", "HermesKit", "Shared", "ShareKit", "ShareExtension", "NotificationService"]
GATEWAY_DIR = "HermesKit/Gateway/"
EXEMPT_PREFIXES = ("App/OpenClaw/", "HermesKit/OpenClaw/", GATEWAY_DIR)
BASELINE = "scripts/gateway-lint-baseline.json"

RE_CALL = re.compile(r'\.call\(\s*"([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)+)"')
RE_REST = re.compile(r'"(/api/[^"]*)"')  # any /api/ literal, however the call is wrapped
# Rule 2: the migrated slice. Raw occurrences must be zero outside the gateway folder.
MIGRATED = re.compile(
    r'"(?:projects\.(?:tree|project_sessions|create|update|delete|add_folder|remove_folder|archive|restore|'
    r'set_primary|discover_repos|record_repos)|session\.workspace\.move|project_membership|project_id)"'
)

def root_dir() -> Path:
    return Path(__file__).resolve().parent.parent

def swift_files(root: Path):
    for d in SCAN_DIRS:
        base = root / d
        if not base.exists():
            continue
        for p in sorted(base.rglob("*.swift")):
            rel = p.relative_to(root).as_posix()
            if rel.startswith(EXEMPT_PREFIXES):
                continue
            yield p, rel

def counts(root: Path) -> dict[str, int]:
    out: dict[str, int] = {}
    for p, rel in swift_files(root):
        n = 0
        for line in p.read_text(encoding="utf-8", errors="replace").splitlines():
            code = line.split("//", 1)[0]
            n += len(RE_CALL.findall(code)) + len(RE_REST.findall(code))
        if n:
            out[rel] = n
    return out

def hard_errors(root: Path) -> list[str]:
    errs = []
    for p, rel in swift_files(root):
        for i, line in enumerate(p.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
            code = line.split("//", 1)[0]
            for m in MIGRATED.finditer(code):
                errs.append(f"[GatewayLint.rawMigratedString] {rel}:{i}: {m.group(0)} — use HermesKit/Gateway/ API instead")
    return errs

def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--update-baseline", action="store_true")
    args = ap.parse_args()
    root = root_dir()
    now = counts(root)
    if args.update_baseline:
        (root / BASELINE).write_text(json.dumps({"version": 1, "files": dict(sorted(now.items()))}, indent=2) + "\n")
        print(f"gateway-lint: baseline written ({len(now)} files, {sum(now.values())} raw calls remain)")
        return 0
    errs = hard_errors(root)
    base_path = root / BASELINE
    if not base_path.exists():
        errs.append(f"[GatewayLint] missing {BASELINE}; run python3 scripts/gateway-lint.py --update-baseline")
    else:
        base = json.loads(base_path.read_text()).get("files", {})
        for rel, n in sorted(now.items()):
            allowed = base.get(rel, 0)
            if n > allowed:
                errs.append(f"[GatewayLint.rawGatewayCall] {rel}: {n} raw .call/rest site(s), baseline allows {allowed} — add a typed helper in HermesKit/Gateway/ instead")
        for rel, allowed in sorted(base.items()):
            if rel not in now:
                print(f"gateway-lint: {rel} is now clean (was {allowed}); run --update-baseline to lock it in")
    if errs:
        print(f"gateway-lint FAILED ({len(errs)} issue(s)):", file=sys.stderr)
        for e in errs:
            print(e, file=sys.stderr)
        return 1
    total = sum(now.values())
    print(f"gateway-lint PASSED: migrated domains clean; {total} raw call site(s) remain across {len(now)} files (ratchet)")
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
