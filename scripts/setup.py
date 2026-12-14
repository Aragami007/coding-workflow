#!/usr/bin/env python3
"""Repo setup for the code workflow. Adds files only; never overwrites; rerun is a no-op.
--refresh also adds missing settings entries and overwrites .code/ files that differ from the plugin's copy."""
import json, os, re, shutil, subprocess, sys
from pathlib import Path

here = Path(__file__).resolve().parent
sys.path.insert(0, str(here))
import providers as P

T = here.parent / "templates"
root = Path.cwd()
added = []
raw_args = sys.argv[1:]
refresh = "--refresh" in raw_args
provider_arg = None
args = []
it = iter(raw_args)
for a in it:
    if a == "--refresh":
        continue
    if a == "--provider":
        provider_arg = next(it, "")
    elif a.startswith("--provider="):
        provider_arg = a.split("=", 1)[1]
    else:
        args.append(a)
if provider_arg and provider_arg not in P.VALID_PROVIDERS:
    sys.exit(f"setup: unknown provider '{provider_arg}' (expected: {', '.join(P.VALID_PROVIDERS)})")
prov = P.get(provider_arg) if provider_arg else P.for_repo(root)


updated = []


def put(src, dst, mode=None, owned=False):  # owned: the plugin's own file, so --refresh overwrites a stale copy
    dst = root / dst
    if dst.exists():
        if owned and refresh and dst.resolve().is_relative_to((root / '.code').resolve()) and dst.read_bytes() != Path(src).read_bytes():
            shutil.copyfile(src, dst)  # copyfile keeps the repo's file mode
            updated.append(str(dst.relative_to(root)))
        return
    dst.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(src, dst)
    if mode:
        dst.chmod(mode)
    added.append(str(dst.relative_to(root)))


def sh(*a):
    try:
        r = subprocess.run(a, capture_output=True, text=True)
        return r.returncode, r.stdout + r.stderr
    except FileNotFoundError:
        return 127, ""


code = [p for p in root.rglob("*") if p.is_file() and ".git" not in p.parts and ".worktrees" not in p.parts
        and p.suffix not in (".md", "") and p.name != "LICENSE"]
mode = "existing" if code else "new"

put(T / "AGENTS.md", "AGENTS.md")
put(T / "CODING_STANDARDS.md", "CODING_STANDARDS.md")
put(T / ".worktreeinclude", ".worktreeinclude")
put(T / "ci" / "check.yml", ".github/workflows/check.yml")
put(T / "ci" / "automerge.yml", ".github/workflows/automerge.yml")
# The plugin's own repo runs its gates from scripts/ in ci.yml: a gates.yml and .code/ copies there would duplicate the
# gate jobs and go stale whenever scripts/ changes (a stale .code/cwlib.py would disagree with cw on fingerprints).
plugin_repo = (root / ".claude-plugin" / "plugin.json").exists() and (root / "scripts" / "check-version.sh").exists()
if not plugin_repo:
    put(T / "ci" / "gates.yml", ".github/workflows/gates.yml")
for f in ("lint-tickets.py",) if plugin_repo else ("lint-tickets.py", "check-version.sh", "check-spec-compliance.sh", "check-blockers.sh", "cwlib.py"):  # cwlib.py: the gates and cw share one fingerprint
    put(here / f, f".code/{f}", owned=True)
for d in ("docs/adr", "docs/specs", "docs/tickets"):
    (root / d).mkdir(parents=True, exist_ok=True)
    keep = root / d / ".gitkeep"
    if not any((root / d).iterdir()):
        keep.touch(); added.append(f"{d}/.gitkeep")

if mode == "new":
    pkg = re.sub(r"[^a-z0-9]+", "_", (args[0] if args else root.name).lower()).strip("_") or "app"
    sk = T / "skeleton" / "python"
    for f in sk.rglob("*"):
        if f.is_file():
            rel = str(f.relative_to(sk)).replace("PKG", pkg)
            if rel == "gitignore":
                continue
            if not (root / rel).exists():
                (root / rel).parent.mkdir(parents=True, exist_ok=True)
                (root / rel).write_text(f.read_text().replace("PKG", pkg))
                added.append(rel)
    put(T / "check.python", "check", 0o755)
else:
    if not (root / "check").exists():
        put(T / "check.python", "check", 0o755)
        print("NOTE: ./check is the Python template. Edit it to the tools this repo already uses.")

if mode == "new" and shutil.which("uv") and not (root / "uv.lock").exists():
    if subprocess.run(["uv", "lock", "-q"], cwd=root).returncode == 0:  # lock now, so the first ticket never creates it
        added.append("uv.lock")

gi = root / ".gitignore"
txt = gi.read_text() if gi.exists() else ""
wanted = [".worktrees/", ".env"] + ((T / "skeleton/python/gitignore").read_text().split() if mode == "new" else [])
add = [l for l in dict.fromkeys(wanted) if l not in txt.split()]
if add:
    gi.write_text(txt + ("\n" if txt and not txt.endswith("\n") else "") + "\n".join(add) + "\n")
    added.append(".gitignore (+" + ",".join(add) + ")")

entries = prov.setup_install(root, T, refresh, put, sh, added)

if refresh:  # one line per entry; silent when the repo is current
    for a in added:
        if not a.startswith(".claude/settings.json"):
            print("added " + a)
    for u in updated:
        print("updated " + u)
    for e in entries:
        print("settings: added " + e)
    sys.exit(0)

print(f"mode: {mode}")
print("added: " + (", ".join(added) if added else "nothing (already set up)"))
prov.setup_summary(sh)
