"""Shared helpers for hooks and cw. Standard library only."""
import json, os, re, subprocess, time
from pathlib import Path

EFFORTS = ("low", "medium", "high", "xhigh")
TICKET_RE = re.compile(r"(?:^|/)\.worktrees/ticket-(\d+)(?:/|$)")


def sh(args, cwd=None):
    r = subprocess.run(args, cwd=cwd, capture_output=True, text=True)
    return r.returncode, r.stdout.strip()


def ticket_of(path):
    """Return (NNN, worktree_root, main_root) when path is inside a ticket worktree."""
    m = TICKET_RE.search(str(path))
    if not m:
        return None
    idx = str(path).index("/.worktrees/ticket-")
    main = Path(str(path)[:idx])
    return m.group(1), main / ".worktrees" / f"ticket-{m.group(1)}", main


def state_dir(cwd):
    rc, out = sh(["git", "rev-parse", "--path-format=absolute", "--git-common-dir"], cwd)
    if rc:
        return None
    d = Path(out) / "coding-workflow" / "state"
    d.mkdir(parents=True, exist_ok=True)
    return d


def load(cwd, n):
    d = state_dir(cwd)
    f = d / f"{n}.json" if d else None
    try:
        return json.loads(f.read_text())
    except Exception:
        return {}


def update(cwd, n, **kw):
    d = state_dir(cwd)
    if not d:
        return
    s = load(cwd, n)
    s.update(kw)
    s["ticket"] = n
    tmp = d / f".{n}.tmp"
    tmp.write_text(json.dumps(s, indent=1))
    os.replace(tmp, d / f"{n}.json")  # atomic: parallel tickets never share a file


def ticket_file(root, n):
    g = sorted((Path(root) / "docs" / "tickets").glob(f"{n}-*.md"))
    return g[0] if g else None


def section(text, name):
    m = re.search(rf"^##\s+{re.escape(name)}\s*$(.*?)(?=^##\s|\Z)", text, re.M | re.S | re.I)
    return m.group(1) if m else ""


def may_edit(root, n):
    """Paths listed under '## May edit', or None when the ticket has no usable list."""
    f = ticket_file(root, n)
    if not f:
        return None
    items = []
    for line in section(f.read_text(), "May edit").splitlines():
        m = re.match(r"\s*[-*]\s+`?([^`\s]+)`?", line)
        if m:
            items.append(m.group(1))
    return items or None


def allowed(rel, patterns, n, root):
    import fnmatch
    tf = ticket_file(root, n)
    if rel == "GLOSSARY.md" or (tf and rel == str(tf.relative_to(root))):
        return True
    for p in patterns:
        if fnmatch.fnmatch(rel, p) or rel == p.rstrip("/") or rel.startswith(p.rstrip("/") + "/"):
            return True
    return False


def now():
    return int(time.time())


def advisor_calls(path):
    """Count advisor calls in a transcript: distinct server_tool_use blocks named advisor. See docs/spikes.md."""
    ids = set()
    try:
        for line in open(path):
            if '"server_tool_use"' not in line:
                continue
            try:
                content = json.loads(line).get("message", {}).get("content", [])
            except ValueError:
                continue
            ids |= {b.get("id") for b in content if isinstance(b, dict)
                    and b.get("type") == "server_tool_use" and b.get("name") == "advisor"}
    except (OSError, TypeError):
        return 0
    return len(ids)


def pr_of(root, n):
    try:
        rc, out = sh(["gh", "pr", "list", "--head", f"ticket/{n}", "--state", "all",
                      "--json", "number,state,reviewDecision", "--limit", "1"], root)
        return json.loads(out)[0] if rc == 0 else None
    except (OSError, ValueError, IndexError):
        return None  # no gh, no remote or no PR: treated as not merged


def base_branch(main_root, n):
    """main, or ticket/<blocker> while the blocker's PR is not merged."""
    tf = ticket_file(main_root, n)
    m = re.search(r"^Blocked by:\s*#?(\d+)", tf.read_text(), re.M) if tf else None
    if m and sh(["git", "rev-parse", "--verify", f"ticket/{m.group(1)}"], main_root)[0] == 0:
        pr = pr_of(main_root, m.group(1))
        if not pr or pr["state"] != "MERGED":
            return f"ticket/{m.group(1)}"
    return "main"


class NoBase(Exception):
    """The review base could not be derived. str(e) is the user-facing message."""


def review_base(root, n):
    """Derived, never stored: the review base cannot move when a session restarts.
    Raises NoBase instead of returning an empty string."""
    t = ticket_of(root)
    b = base_branch(t[2] if t else root, n)
    rc, out = sh(["git", "merge-base", b, "HEAD"], root)
    if rc or not out:
        raise NoBase(f"Scope guard: no review base for ticket {n} (git merge-base {b} HEAD failed).")
    return out


def transcripts_of(s):
    """Transcript paths of a state dict; an old state file's single transcript_path counts as one."""
    if "transcripts" in s:
        return list(s["transcripts"] or [])
    return [s["transcript_path"]] if s.get("transcript_path") else []


def advisor_total(s):
    return sum(advisor_calls(p) for p in transcripts_of(s))


def ticket_title(f):
    return re.sub(r"^#\s*\d+:\s*", "", f.read_text().splitlines()[0])


def issue_of(text):
    m = re.search(r"^Issue:\s*#(\d+)\s*$", text, re.M)
    return m.group(1) if m else None


def gh_json(args, root, default):
    rc, out = sh(["gh"] + args, root)
    try:
        return json.loads(out) if rc == 0 else default
    except ValueError:
        return default
