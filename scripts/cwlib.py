"""Shared helpers for hooks and cw. Standard library only."""
import contextlib, fcntl, hashlib, json, sys, os, re, shutil, subprocess, tempfile, time
from pathlib import Path

EFFORTS = ("low", "medium", "high", "xhigh")
TICKET_RE = re.compile(r"(?:^|/)\.worktrees/ticket-(\d+)(?:/|$)")


def sh(args, cwd=None):
    r = subprocess.run(args, cwd=cwd, capture_output=True, text=True)
    return r.returncode, r.stdout.strip()


def ver_key(v):
    """Sort key for plugin versions: 0.2.0 > 0.2.0-rc10 > 0.2.0-rc9; 0.10.0 > 0.9.0."""
    core, _, pre = v.split("+")[0].partition("-")
    return (tuple(int(x) for x in core.split(".") if x.isdigit()), not pre,
            tuple((1, int(x)) if x.isdigit() else (0, x) for x in re.findall(r"\d+|[A-Za-z]+", pre)))


def version_above(cwd, base="origin/main"):
    """One patch above the plugin.json version on `base` (0.2.12 -> 0.2.13), or None when base has none.
    Rule: bump the core's patch and drop any pre-release, so 0.3.0-rc2 -> 0.3.1, which ver_key puts above it."""
    rc, out = sh(["git", "show", f"{base}:.claude-plugin/plugin.json"], cwd)
    if rc:
        return None
    a, b, c = (int(x) for x in json.loads(out)["version"].split("+")[0].partition("-")[0].split("."))
    return f"{a}.{b}.{c + 1}"


def version_only(old, new):
    """True when two plugin.json texts differ only in the top-level version."""
    try:
        o, n = json.loads(old), json.loads(new)
    except ValueError:
        return False
    return o != n and {**o, "version": 0} == {**n, "version": 0}


def newest_installed():
    """(version, path) of the newest installed plugin version, or None. CW_PLUGIN_CACHE overrides the cache for tests."""
    cache = Path(os.environ.get("CW_PLUGIN_CACHE") or Path.home() / ".claude/plugins/cache/coding-workflow/code")
    found = [d for d in cache.glob("[0-9]*.[0-9]*.[0-9]*") if (d / "scripts/cw").is_file()]
    return max(((d.name, d) for d in found), key=lambda x: ver_key(x[0]), default=None)


def running_version():
    return json.loads((Path(__file__).resolve().parent.parent / ".claude-plugin/plugin.json").read_text())["version"]


def stale_version():
    """The newest installed version when this cw is older than it, else None."""
    new = newest_installed()
    return new[0] if new and ver_key(new[0]) > ver_key(running_version()) else None


def codex_companion():
    found = (Path.home() / ".claude/plugins/cache/openai-codex/codex").glob("*/scripts/codex-companion.mjs")
    return max(found, key=lambda p: ver_key(p.parent.parent.name), default=None)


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
    with _state_lock(d, n):
        s = load(cwd, n)
        phase = kw.get("phase")
        if s.get("phase") in LIMIT_PHASES:  # only cw start (which passes blocked_from) and a merge lift a limit block
            if phase and phase != "merged" and "blocked_from" not in kw:
                del kw["phase"]
                if phase in PR_OPEN:  # any other later phase (a sync or CI block, a fix) must not hide that the PR exists
                    kw["blocked_from"] = phase
        elif phase in LIMIT_PHASES:
            kw["blocked_from"] = s.get("phase")  # read under the lock: a phase written during a Usage recount counts
        # after the limit block: a phase it drops is no change
        if "phase" in kw and kw["phase"] != s.get("phase") and needs_user(kw["phase"]):
            s["notify_pending"] = _queue(s) + [kw["phase"]]  # notify() sends these, from outside the sandbox
        s.update(kw)
        s["ticket"] = n
        _write(d, n, s)


def _queue(s):
    q = s.get("notify_pending")
    return q if isinstance(q, list) else []


def _write(d, n, s):
    tmp = d / f".{n}.tmp"
    tmp.write_text(json.dumps(s, indent=1))
    os.replace(tmp, d / f"{n}.json")  # atomic: parallel tickets never share a file


@contextlib.contextmanager
def _state_lock(d, n):
    """Held for one read and write of the state file. Not ticket_lock: cw pr and cw review write while holding that."""
    with open(d / f"{n}.state.lock", "w") as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        yield


# every Blocked phase (smoke.sh asserts none is missing). A closed list: the phase goes to ntfy, and a session sets phases
BLOCKED_PHASES = tuple(f"blocked-{x}" for x in ("budget", "build", "ci", "rebase", "review", "sync", "timeout"))
SENDER_KEYS = ("tmux", "tmux_pane", "notify_pending")  # the unsandboxed hook sends with these; cw status set refuses them


def needs_user(phase):
    """A change to this phase is one the user is told about."""
    return phase == "pr" or phase in BLOCKED_PHASES


def topic_file():
    """The ntfy topic, the user's secret. CW_CONFIG_DIR overrides the folder for tests."""
    return Path(os.environ.get("CW_CONFIG_DIR") or Path.home() / ".config/coding-workflow") / "ntfy-topic"


def ntfy_topic():
    try:
        t = topic_file().read_text().strip()
    except (OSError, UnicodeDecodeError):
        return None
    return t if re.fullmatch(r"[A-Za-z0-9_-]{1,64}", t) else None


def channels(pane):
    """{channel: (set up, how to set it up)}. pane: the session's tmux pane, or any true value to ask about tmux itself."""
    return {"ntfy": (bool(ntfy_topic() and shutil.which("curl")), "run: cw notify setup (needs curl)"),
            "desktop": (bool(shutil.which("notify-send")), "install notify-send (package libnotify or libnotify-bin)"),
            "tmux": (bool(pane and shutil.which("tmux")), "install tmux and start sessions inside it (cw run does)")}


def _quiet(args):
    """(ok, stdout) of a notification command. Its output stays off the hook's; a hang or a missing program is a failure."""
    try:
        r = subprocess.run(args, capture_output=True, text=True, timeout=10, stdin=subprocess.DEVNULL)
    except (OSError, ValueError, subprocess.SubprocessError):
        return False, ""
    return r.returncode == 0, r.stdout.strip()


def send(message, tmux=None, pane=None, window=None, worktree=None):
    """Send `message` to every set-up channel: {channel: sent}. tmux: the session's $TMUX and pane, so the call reaches its
    server and no other; rename the pane's window to `window` (when given, and only for a pane inside `worktree`) and ring its bell."""
    ready, sent = {k for k, (ok, _) in channels(tmux and pane).items() if ok}, {}
    if "ntfy" in ready:  # a public server: the caller passes the ticket and phase only
        sent["ntfy"] = _quiet(["curl", "-fsS", "-m", "10", "-H", f"Title: {message}", "--data-raw", message,
                               f"https://ntfy.sh/{ntfy_topic()}"])[0]
    if "desktop" in ready:
        sent["desktop"] = _quiet(["notify-send", message])[0]
    if "tmux" in ready:
        sent["tmux"] = _mark_window(message, tmux, pane, window, worktree)
    return sent


def _mark_window(message, tmux, pane, window, worktree):
    socket, pid = (tmux.split(",") + [""])[:2]  # $TMUX is socket,server pid,session
    # only tmux's own socket folder, which the sandbox cannot write: the value comes from the state file, which it can, and
    # a tmux server can make its client run a command
    home = os.path.join(os.environ.get("TMUX_TMPDIR") or "/tmp", f"tmux-{os.getuid()}")
    socket = os.path.realpath(socket)  # once: tmux gets the path that was checked, not a link that can change
    if os.path.dirname(socket) != os.path.realpath(home):
        return False
    base = ["tmux", "-S", socket]
    if _quiet([*base, "display-message", "-p", "#{pid}"])[1] != pid:
        return False  # the session's server is gone; a new one on the socket reuses pane ids
    if window:  # the pane id comes from the state file too: mark it only when it sits in this ticket's worktree
        at = _quiet([*base, "display-message", "-p", "-t", pane, "#{pane_current_path}"])[1]
        if not at or not Path(os.path.realpath(at)).is_relative_to(os.path.realpath(worktree)):
            return False
    ok = _quiet([*base, "rename-window", "-t", pane, window] if window else [*base, "display-message", "-t", pane, message])[0]
    if window:
        _quiet([*base, "set-option", "-w", "-t", pane, "monitor-bell", "on"])  # off would drop the bell
    tty = _quiet([*base, "display-message", "-p", "-t", pane, "#{pane_tty}"])[1]
    try:  # tmux has no command for the alert flag; a bell on the pane's tty sets it
        fd = os.open(tty, os.O_WRONLY | os.O_NOCTTY | os.O_NONBLOCK)
        if not os.isatty(fd):
            ok = False
        else:
            os.write(fd, b"\a")
        os.close(fd)
    except OSError:
        return False
    return ok


def notify(cwd, n):
    """Send ticket n's pending notifications, once each; never raises. Call it only outside the sandbox (hooks, cw ci,
    review, sync, restack): inside, no channel is reachable and the pending mark would be lost."""
    try:
        if not _queue(load(cwd, n)):
            return
        d = state_dir(cwd)
        with open(d / f"{n}.notify.lock", "w") as lock:  # one sender at a time; update() does not wait for it
            fcntl.flock(lock, fcntl.LOCK_EX)
            while pending := _queue(s := load(cwd, n)):
                try:
                    if needs_user(pending[0]):  # again here: the state file is writable from the sandbox
                        send(f"{n} {pending[0]}", s.get("tmux"), s.get("tmux_pane"), f"{n}!",
                             d.parents[2] / ".worktrees" / f"ticket-{n}")  # d: <main>/.git/coding-workflow/state
                finally:  # dropped after its one try; the rest stay queued until theirs
                    with _state_lock(d, n):
                        s = load(cwd, n)
                        _write(d, n, {**s, "notify_pending": _queue(s)[1:]})
    except Exception as e:  # a notification never stops a session
        print(f"cw: notify failed: {e}", file=sys.stderr)


@contextlib.contextmanager
def ticket_lock(cwd, n):
    """The per-ticket lock (<state dir>/NNN.lock), held for the block: cw pr and cw review record and read the verdict under it.
    Not re-entrant: take it once, at the outermost step. Blocks until the other holder lets go."""
    d = state_dir(cwd)
    with open(d / f"{n}.lock", "w") as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        yield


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


PR_FIELDS = "number,state,reviewDecision,labels,url,headRefOid"
PR_INDEX_LIMIT = 200
_pr_index = {}  # root -> (monotonic time, {head: newest PR} or None)


def pr_index(root, ttl=None):
    """Every PR's newest per head branch, from one gh call, kept `ttl` seconds in this process: cw watch and cw run poll every
    ticket, and a call per ticket per poll spent the API rate limit (sim-run). None when gh fails or a PR lacks its head."""
    ttl = float(os.environ.get("CW_PR_TTL", 10)) if ttl is None else ttl  # under cw run's 30 s pass: each pass reads afresh
    hit = _pr_index.get(root)
    if hit and time.monotonic() - hit[0] < ttl:
        return hit[1]
    idx = None
    try:
        rc, out = sh(["gh", "pr", "list", "--state", "all", "--json", PR_FIELDS + ",headRefName,baseRefName", "--limit", str(PR_INDEX_LIMIT)], root)
        prs = json.loads(out) if rc == 0 else None
        if isinstance(prs, list) and all(isinstance(p, dict) and p.get("headRefName") for p in prs):
            idx = {"_complete": len(prs) < PR_INDEX_LIMIT}  # a full page may have cut off an older PR
            for p in prs:  # newest first
                idx.setdefault(p["headRefName"], p)
    except (OSError, ValueError):
        idx = None
    _pr_index[root] = (time.monotonic(), idx)
    return idx


def pr_of(root, n):
    idx = pr_index(root)
    if idx is not None:
        if f"ticket/{n}" in idx:
            return idx[f"ticket/{n}"]
        if idx["_complete"]:
            return None
    try:
        rc, out = sh(["gh", "pr", "list", "--head", f"ticket/{n}", "--state", "all", "--json", PR_FIELDS, "--limit", "1"], root)
        return json.loads(out)[0] if rc == 0 else None
    except (OSError, ValueError, IndexError):
        return None  # no gh, no remote or no PR: treated as not merged


HOLD = "hold"  # the label that keeps auto-merge off a ticket PR


def pr_jobs(text):
    """The check names of a workflow file that runs on pull_request: each job's `name:`, else its id. [] for any other trigger.
    Line based (no YAML library): top-level `on:` and `jobs:` keys, jobs one indent level in."""
    lines = text.splitlines()
    tops = [i for i, x in enumerate(lines) if x[:1] not in ("", " ", "#", "\t")]

    def block(key):
        for k, i in enumerate(tops):
            if re.match(rf"""["']?{key}["']?\s*:""", lines[i]):
                return lines[i:tops[k + 1] if k + 1 < len(tops) else len(lines)]
        return []
    if not re.search(r"\bpull_request\b", "\n".join(block("on"))):
        return []
    jobs, ind, sub = [], None, None
    for x in block("jobs")[1:]:
        if not x.strip() or x.lstrip().startswith("#"):
            continue
        d = len(x) - len(x.lstrip())
        ind = d if ind is None else ind
        if d == ind and (m := re.match(r"([\w-]+):", x.strip())):
            jobs.append([m[1], False])  # [name, named?]
            sub = None
        elif jobs and d > ind:
            sub = d if sub is None else sub
            if d == sub and not jobs[-1][1] and (m := re.match(r"name:\s*(.+?)\s*$", x.strip())) and "${{" not in m[1]:
                jobs[-1] = [m[1].strip("'\""), True]
    return [j[0] for j in jobs]


def required_checks(root):
    """The checks branch protection on main must require: the three gates and every job of the pull_request workflows in
    .github/workflows (automerge.yml left out). A repo with no plugin.json has no `version` check to require."""
    names = {"spec-compliance", "blockers", "version"}
    for f in sorted((Path(root) / ".github" / "workflows").glob("*.y*ml")):
        if f.name != "automerge.yml":
            names |= set(pr_jobs(f.read_text()))
    if not (Path(root) / PLUGIN_JSON).is_file():
        names.discard("version")
    return sorted(names)


def ci_verdict(checks):
    """pass, fail or pending for a list of gh check runs (their `bucket` field). Fail waits until nothing is pending."""
    b = {c.get("bucket") for c in checks}
    if b - {"pass", "skipping", "fail", "cancel"}:  # pending, or a bucket this code does not know
        return "pending"
    return "fail" if b & {"fail", "cancel"} else "pass"


CI_ERR = re.compile(r"##\[error\]|\b(error|errors|fail|failed|failure|fatal|panic|traceback|exception|assert\w*)\b|exit code|✗|✘", re.I)
CI_NOISE = re.compile(r"^##\[(group|endgroup|debug|warning)\]|^(shell|env):|^\s*$")


def ci_error_lines(log, cap=25):
    """The error lines of a `gh run view --log-failed` text, without job/step/timestamp prefixes or setup noise.
    No line looks like an error: the last 10 non-noise lines. At most `cap` lines."""
    rows = []
    for line in log.splitlines():
        text = re.sub(r"\x1b\[[0-9;]*m", "", line.split("\t", 2)[-1])
        text = re.sub(r"^\d{4}-\d\d-\d\dT[\d:.]+Z\s?", "", text).rstrip()
        if not CI_NOISE.search(text):
            rows.append(text)
    errs = [t for t in rows if CI_ERR.search(t)] or rows[-10:]
    return errs[:cap]


def blockers_of(main_root, n, text=None):
    """Every blocker ticket number from 'Blocked by:' (#001, #002 ...), in order; [] for none."""
    if text is None:
        tf = ticket_file(main_root, n)
        text = tf.read_text() if tf else ""
    m = re.search(r"^Blocked by:(.*)$", text, re.M)
    return re.findall(r"#?(\d+)", m.group(1)) if m else []


PR_OPEN = ("pr", "ci", "ci-pass")  # the build's own phases once its PR is open
PR_LATE = ("pr", "ci", "ci-pass", "blocked-ci", "merged")  # phases that mean the ticket's PR exists (cw run: far enough to stack on)


def ticket_text(root, n):
    """The ticket file's text, from the checkout or else from origin/main; None when neither has it."""
    tf = ticket_file(root, n)
    if tf:
        return tf.read_text()
    p = _ticket_path_at(root, n, "origin/main")
    rc, out = sh(["git", "show", f"origin/main:{p}"], root) if p else (1, "")
    return out if rc == 0 else None


def find_cycle(root, nums):
    """A 'Blocked by:' cycle reachable from the tickets nums, as [a, b, a], or None. Unnamed tickets on the way count."""
    seen = {}  # ticket -> 1 on the current path, 2 finished

    def visit(n, path):
        if seen.get(n) == 1:
            return path[path.index(n):] + [n]
        if seen.get(n) == 2:
            return None
        seen[n] = 1
        for b in blockers_of(root, n, ticket_text(root, n) or ""):
            if c := visit(b.zfill(3), path + [n]):
                return c
        seen[n] = 2
        return None
    return next((c for n in nums if (c := visit(n, []))), None)


def stack_ref(main_root, b):
    """The branch ref a stacked ticket builds on: local ticket/<b>, or origin/ticket/<b> when only that exists."""
    for ref in (f"ticket/{b}", f"origin/ticket/{b}"):
        if sh(["git", "rev-parse", "--verify", "-q", ref], main_root)[0] == 0:
            return ref
    return None


def _merged_into(root, tip, m):
    """Did a merge bring commit `tip` into branch `m`? It is an ancestor of m but not on m's first-parent line: a tip on that
    line is a commit of m itself, which is where a just-started ticket branch points before its first commit."""
    if not (tip and _rev(root, m) and _is_ancestor(root, tip, m)):
        return False
    return tip not in sh(["git", "rev-list", "--first-parent", m], root)[1].split()


def _unmerged_ref(main_root, b, offline=False):
    """The branch of blocker b while its PR is not merged, else None.
    Merged is read from git first (a merge commit brought the blocker's tip into main or origin/main), so the
    answer holds inside the sandbox, where gh may have no token; gh covers squash, rebase and fast-forward merges."""
    ref = stack_ref(main_root, b)
    if not ref:
        return None
    tip = _rev(main_root, ref)
    # git can tell only for a tip that is b's own commit: a stacked branch with no commit yet points at its blocker's tip,
    # which that blocker's merge brought into main (sim-run). A tip one of b's blockers' branches holds is left to gh.
    pats = [f"refs/{w}ticket/{x.zfill(3)}" for x in blockers_of(main_root, b, ticket_text(main_root, b) or "") for w in ("heads/", "remotes/origin/")]
    others = sh(["git", "for-each-ref", "--contains", tip, "--format=%(refname)", *pats], main_root)[1].split() if tip and pats else []
    if not others and any(_merged_into(main_root, tip, m) for m in ("origin/main", "main")):
        return None
    if offline:  # no gh: a squash merge is known only from the state file
        return None if load(main_root, b).get("merged") or load(main_root, b).get("phase") == "merged" else ref
    pr = pr_of(main_root, b)
    return ref if not pr or pr.get("state") != "MERGED" else None


def base_branch(main_root, n, text=None, offline=False):
    """main, or the branch of the one blocker whose PR is not merged. Every blocker in
    'Blocked by:' counts. Raises NoBase when more than one is unmerged: a ticket stacks on one branch only."""
    open_ = [(b, r) for b in blockers_of(main_root, n, text) if (r := _unmerged_ref(main_root, b, offline))]
    if len(open_) > 1:
        raise NoBase(f"ticket {n} has {len(open_)} unmerged blockers ({', '.join('#' + b for b, _ in open_)}); "
                     "it can stack on one only. Merge all but one of them, then rerun.")
    return open_[0][1] if open_ else "main"


def _is_ancestor(root, a, b):
    return sh(["git", "merge-base", "--is-ancestor", a, b], root)[0] == 0


def _rev(root, ref):
    rc, out = sh(["git", "rev-parse", "--verify", "-q", ref], root)
    return out if rc == 0 else None


def _ticket_path_at(root, n, ref):
    _, out = sh(["git", "ls-tree", "--name-only", ref, "docs/tickets/"], root)
    return next((x for x in out.splitlines() if re.fullmatch(rf"docs/tickets/{re.escape(n)}-[^/]*\.md", x)), None)


def fetch(cwd, *args):
    """git fetch -q origin [args], retried for a few seconds while another fetch holds a ref lock (cw run starts several
    tickets at once, and cw watch fetches too). The last CompletedProcess."""
    for i in range(6):
        r = subprocess.run(["git", "fetch", "-q", "origin", *args], cwd=cwd, capture_output=True, text=True)
        err = r.stderr + r.stdout
        if r.returncode == 0 or not ("cannot lock ref" in err or ".lock" in err):
            return r
        time.sleep(0.5 + i * 0.5)
    return r


def fresh_base(root, n):
    """Fetch, then return (commit, label, ticket_text) to base a new ticket worktree on.
    main is fast-forwarded to origin/main when behind; a diverged main raises NoBase.
    Raises NoBase when docs/tickets/<n>-*.md is not on the chosen commit."""
    if sh(["git", "remote", "get-url", "origin"], root)[0] == 0:
        r = fetch(root)
        if r.returncode:
            raise NoBase(f"git fetch origin failed: {(r.stderr or r.stdout).strip()}")
    tf = ticket_file(root, n)
    text = tf.read_text() if tf else None
    from_origin = False
    if not tf:
        path = _ticket_path_at(root, n, "origin/main")
        if path:
            rc, out = sh(["git", "show", f"origin/main:{path}"], root)
            if rc == 0:
                text, from_origin = out, True
    b = base_branch(root, n, text)
    if b == "main":
        local, remote = _rev(root, "main"), _rev(root, "origin/main")
        if local and remote and local != remote:
            if _is_ancestor(root, local, remote):
                where = next((w for w, br in _worktrees(root) if br == "refs/heads/main"), None)
                rc = (sh(["git", "-C", where, "merge", "--ff-only", "-q", "origin/main"])[0] if where
                      else sh(["git", "update-ref", "-m", "cw start: fast-forward", "refs/heads/main", remote, local], root)[0])
                if rc:
                    raise NoBase("cannot fast-forward local main to origin/main; commit or stash changes there, then rerun.")
            elif not _is_ancestor(root, remote, local):
                raise NoBase("local main has diverged from origin/main. Rebase or reset it, then rerun.")
        elif remote and not local:
            local = remote
        ref, label = "main", "main"
    else:  # stacked: prefer the pushed blocker branch unless the local one is ahead of it
        bn = b.split("ticket/", 1)[1]
        ref, label = b, b
        rem = _rev(root, f"origin/ticket/{bn}")
        loc = _rev(root, f"ticket/{bn}")
        if rem and (not loc or not _is_ancestor(root, rem, loc)):
            ref, label = f"origin/ticket/{bn}", f"origin/ticket/{bn}"
    sha = _rev(root, ref)
    if not sha:
        raise NoBase(f"base {label} does not exist.")
    path = _ticket_path_at(root, n, sha)
    if not path and from_origin:
        return sha, label, text
    if not path:
        raise NoBase(f"docs/tickets/{n}-*.md does not exist on {label} ({sha[:9]}). Commit and push the ticket to {label}, then rerun.")
    return sha, label, sh(["git", "show", f"{sha}:{path}"], root)[1]


def _worktrees(root):
    """(path, branch ref) of every worktree."""
    out, cur = [], None
    for line in sh(["git", "worktree", "list", "--porcelain"], root)[1].splitlines():
        if line.startswith("worktree "):
            cur = line[9:]
        elif line.startswith("branch ") and cur:
            out.append((cur, line[7:]))
    return out


class NoBase(Exception):
    """The review base could not be derived. str(e) is the user-facing message."""


def review_base(root, n, offline=False):
    """Derived, never stored: the review base cannot move when a session restarts.
    Raises NoBase instead of returning an empty string."""
    t = ticket_of(root)
    b = base_branch(t[2] if t else root, n, offline=offline)
    rc, out = sh(["git", "merge-base", b, "HEAD"], root)
    if offline and b != "main" and not rc and any(_rev(root, m) and _is_ancestor(root, out, m) for m in ("origin/main", "main")):
        b = "main"  # HEAD holds no commit of the blocker's own: the ticket was rebased onto main after a squash merge
        rc, out = sh(["git", "merge-base", b, "HEAD"], root)
    if rc or not out:
        raise NoBase(f"Scope guard: no review base for ticket {n} (git merge-base {b} HEAD failed).")
    # The ticket may have merged origin/<b> while local <b> is stale: take the newer merge-base,
    # or the files that merge brought in count as the ticket's own changes.
    rc2, out2 = sh(["git", "merge-base", f"origin/{b}", "HEAD"], root)
    if rc2 == 0 and out2 and out2 != out and _is_ancestor(root, out, out2):
        return out2
    return out


PLUGIN_JSON = ".claude-plugin/plugin.json"
CONTEXT = 3  # lines of context in a fingerprint: where a hunk sits is told by its neighbours
DIFF_FLAGS = ["--diff-algorithm=myers", "--no-indent-heuristic", "--no-color", "--no-ext-diff", "--no-textconv", "--text"]  # the same hunks on any machine; --text: never "Binary files differ"
GIT_PINS = ["-c", "diff.suppressBlankEmpty=false", "-c", "diff.noprefix=false", "-c", "diff.mnemonicPrefix=false", "-c", "diff.relative=false",
            "-c", "core.bigFileThreshold=512m", "-c", "core.quotePath=true"]  # a user's layout settings, big files read as binary, and path quoting (a repo's own core.quotePath)
REVIEW_FLAGS = [f for f in DIFF_FLAGS if f != "--text"]  # the patch a reviewer reads: binary files show as "Binary files differ"; the fingerprint keeps --text
GIT_ENV_DROP = ("GIT_DIFF_OPTS", "GIT_EXTERNAL_DIFF", "GIT_CONFIG_COUNT", "GIT_CONFIG_PARAMETERS")


def git_env():
    """The environment of the git calls that make a fingerprint (and the diff a reviewer reads): no system or global config,
    no config from the environment, no GIT_DIFF_OPTS or GIT_EXTERNAL_DIFF, so a machine's git settings cannot change it."""
    env = {k: v for k, v in os.environ.items() if k not in GIT_ENV_DROP and not re.fullmatch(r"GIT_CONFIG_(KEY|VALUE)_\d+", k)}
    env.update(GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull)
    return env
STRING = re.compile(rb'"(?:[^"\\]|\\.)*"', re.S)
ENTRY = re.compile(rb'\s*:\s*')


def version_span(b):
    """(start, end) of the text between the quotes of the release version in plugin.json bytes: the "version" key of the
    top-level object, whatever its position. None when there is no such string value."""
    depth, i = 0, 0
    while i < len(b):
        c = b[i:i + 1]
        if c == b'"':
            m = STRING.match(b, i)
            if not m:
                return None
            i = m.end()
            if depth == 1 and m.group()[1:-1] == b"version":
                e = ENTRY.match(b, i)
                v = STRING.match(b, e.end()) if e else None
                if v:
                    return v.start() + 1, v.end() - 1
        else:
            depth += 1 if c in (b"{", b"[") else -1 if c in (b"}", b"]") else 0
            i += 1
    return None


def set_version(b, value):
    """plugin.json bytes with the release version replaced by `value` (bytes); unchanged when there is none."""
    span = version_span(b)
    return b[:span[0]] + value + b[span[1]:] if span else b


def fingerprint_base(root, n):
    """The commit a ticket's fingerprint and review are taken against: merge-base(origin/<base>, HEAD), as CI computes it
    (origin/main for a PR into main, origin/ticket/MMM for a stacked PR). Without that remote ref: the review base."""
    t = ticket_of(root)
    main_root = t[2] if t else root
    b = base_branch(main_root, n)
    if b == "main":  # a blocker counted merged (gh) that shares commits with this branch which origin/main lacks: fetch, or the
        # base moves with the next fetch of any process. The shared part, not the blocker's tip: it may have moved on after the fork
        tips = [_rev(root, f"{w}ticket/{x.zfill(3)}") for x in blockers_of(main_root, n, ticket_text(main_root, n) or "") for w in ("origin/", "")]
        shared = [sh(["git", "merge-base", x, "HEAD"], root)[1] for x in tips if x]
        if any(m and not _is_ancestor(root, m, "origin/main") for m in shared):
            fetch(root, "main")  # still missing after it: a squash merge, which cw restack handles (sim-run)
    rc, out = sh(["git", "merge-base", f"origin/{b}", "HEAD"], root)
    return out if rc == 0 and out else review_base(root, n)


def lf_lines(b):
    """Lines of a patch, split on LF only (bytes.splitlines also splits on a bare CR, which a changed line may contain)."""
    return re.findall(rb"[^\n]*\n|[^\n]+", b)


def _normal(f):
    """One file of a diff, without what depends on the surrounding code and not on the change: the blob ids of its index
    line (binary files keep the new one, as they have no hunks) and the numbers of its hunk headers. What is left is the
    change with its context lines, so a hunk is anchored by its neighbours and not by a line number."""
    out, hunks = [], False
    for line in f:
        if line.startswith(b"@@"):
            hunks = True
            out.append(b"@@\n")
        elif not hunks and line.startswith(b"index "):
            ids = line.split()[1].split(b"..")
            if any(ln.startswith(b"Binary files") or ln.startswith(b"GIT binary patch") for ln in f):
                out.append(b"index ..%s\n" % ids[-1])
        else:
            out.append(line)
    return out


def _manifest_diff(cwd, base, tip):
    """The plugin.json hunks of the diff from `base` to `tip` with its release version masked in both copies: None when
    a copy is missing (kept as git shows it), [] when only the version changed. Raises RuntimeError when git fails."""
    blobs = [subprocess.run(["git", "show", f"{ref}:{PLUGIN_JSON}"], cwd=cwd, capture_output=True) for ref in (base, tip)]
    if any(b.returncode for b in blobs):
        return None
    old, new = (set_version(b.stdout, b"V") for b in blobs)
    if old == new:
        return []
    with tempfile.TemporaryDirectory(prefix="cw-fp-") as tmp:
        (Path(tmp) / "a").write_bytes(old)
        (Path(tmp) / "b").write_bytes(new)
        r = subprocess.run(["git", *GIT_PINS, "diff", "--no-index", f"-U{CONTEXT}", *DIFF_FLAGS, "a", "b"], cwd=tmp, capture_output=True, env=git_env())
    if r.returncode not in (0, 1):
        raise RuntimeError(f"git diff --no-index failed: {r.stderr.decode(errors='replace').strip()}")
    lines = lf_lines(r.stdout)
    return lines[next((i for i, ln in enumerate(lines) if ln.startswith(b"@@")), len(lines)):]


def fingerprint(cwd, base, tip="HEAD"):
    """The fingerprint of a ticket's own change: a hash of the diff from `base` to `tip` (a commit; every read is of that
    commit, never of the checkout), with three lines of context and no hunk numbers or blob ids, so a merge of main away
    from the change keeps it and a whitespace edit or a hunk moved to other lines does not. plugin.json is compared without its release
    version. '' when there is no diff. Plumbing (diff-tree) with the diff settings pinned, so no user diff config counts; the diff stays bytes.
    Spec compliance: the verdict is tied to this value."""
    r = subprocess.run(["git", *GIT_PINS, "diff-tree", "-p", f"-U{CONTEXT}", "--full-index", "--no-renames", *DIFF_FLAGS, base, tip],
                       cwd=cwd, capture_output=True, env=git_env())
    if r.returncode or not r.stdout:
        return ""
    files, cur = [], None
    for line in lf_lines(r.stdout):
        if line.startswith(b"diff --git "):
            cur = [line]
            files.append(cur)
        elif cur is not None:
            cur.append(line)
    head, out = b"diff --git a/%s b/%s" % (PLUGIN_JSON.encode(), PLUGIN_JSON.encode()), []
    for f in files:
        try:
            hunks = _manifest_diff(cwd, base, tip) if f[0].rstrip(b"\r\n") == head else None
        except RuntimeError:
            return ""
        if hunks is None:
            out += _normal(f)
        elif hunks:  # a version-only change leaves none and the file drops out; modes stay in the header
            out += _normal(f[:next((i for i, ln in enumerate(f) if ln.startswith(b"@@")), len(f))] + hunks)
        elif any(ln.startswith((b"old mode", b"new mode")) for ln in f):
            out += _normal([ln for ln in f[:next((i for i, ln in enumerate(f) if ln.startswith(b"@@")), len(f))]
                            if not ln.startswith((b"--- ", b"+++ "))])  # the same header with and without a version bump
    return hashlib.sha256(b"".join(out)).hexdigest()[:40] if out else ""


def stray(wt):
    """Uncommitted or untracked paths in a worktree (porcelain lines), without sandbox placeholders:
    an empty file in a dot path is not work."""
    lines = subprocess.run(["git", "status", "--porcelain"], cwd=wt, capture_output=True, text=True).stdout.splitlines()
    return [f for f in lines
            if not (f.startswith("?? ") and any(x.startswith(".") for x in Path(f[3:]).parts)
                    and (Path(wt) / f[3:]).is_file() and (Path(wt) / f[3:]).stat().st_size == 0)]


def transcripts_of(s):
    """Transcript paths of a state dict; an old state file's single transcript_path counts as one."""
    if "transcripts" in s:
        return list(s["transcripts"] or [])
    return [s["transcript_path"]] if s.get("transcript_path") else []


def advisor_total(s):
    return sum(advisor_calls(p) for p in transcripts_of(s))


USAGE_KEYS = (("input", "input_tokens"), ("output", "output_tokens"),
              ("cache_write", "cache_creation_input_tokens"), ("cache_read", "cache_read_input_tokens"))


def usage_total(s):
    """Token counts over the ticket's transcripts, or None when none can be read.
    A message id counts once across all transcripts (last line wins). Unreadable files and half-written lines are skipped."""
    seen, readable = {}, False
    for path in transcripts_of(s):
        try:
            with open(path, "rb") as f:
                for raw in f:
                    if b'"usage"' not in raw:
                        continue
                    try:
                        m = json.loads(raw.decode()).get("message", {})
                        if m.get("id") and isinstance(m.get("usage"), dict):
                            seen[m["id"]] = m["usage"]
                    except (ValueError, AttributeError):  # includes UnicodeDecodeError
                        continue
            readable = True
        except (OSError, TypeError):
            continue
    return {k: sum(u.get(f) or 0 for u in seen.values()) for k, f in USAGE_KEYS} if readable else None


LIMITS = {"Timeout": (1, 240), "Budget": (100_000, 20_000_000)}  # minutes, tokens; lint-tickets.py has a standalone copy
LIMIT_PHASES = ("blocked-timeout", "blocked-budget")
LIMIT_KEYS = ("timeout", "budget", "limit_start", "usage", "usage_at", "transcripts", "blocked_from")  # no session sets these


def limit_value(name, text):
    """A Timeout (minutes) or a Budget (tokens: 3M, 800k or a plain number) as an int inside LIMITS, or None."""
    m = re.fullmatch(r"([0-9]+(?:\.[0-9]+)?)([kM]?)", text)
    if not m or (name == "Timeout" and (m[2] or "." in m[1])):
        return None
    v = round(float(m[1]) * {"": 1, "k": 1000, "M": 1_000_000}[m[2]])
    lo, hi = LIMITS[name]
    return v if lo <= v <= hi else None


def build_phase(s):
    """The phase the build had reached: of a ticket blocked on a limit, the one before the block. cw sync and cw run
    go by it, so a PR stays in the queue."""
    return s.get("blocked_from") if s.get("phase") in LIMIT_PHASES else s.get("phase")


def limit_hit(cwd, n, transcript=None, recount=False):
    """The blocked-timeout or blocked-budget phase of a ticket past a limit (recording it), else None.
    A ticket with no limits is never read further or written. Usage is counted at most once a minute, unless `recount`."""
    s = load(cwd, n)
    if s.get("phase") in LIMIT_PHASES:
        return s["phase"]
    if not (s.get("timeout") or s.get("budget")):
        return None
    t, kw, hit = now(), {}, None
    ts = transcripts_of(s)
    if transcript and transcript not in ts:
        ts = kw["transcripts"] = ts + [transcript]
    if s.get("timeout") and t - s.get("limit_start", t) >= s["timeout"] * 60:
        hit = "blocked-timeout"
    elif s.get("budget"):
        usage = s.get("usage")
        if recount or t - s.get("usage_at", 0) >= 60:
            usage = usage_total({"transcripts": ts})
            kw.update(usage=usage, usage_at=t)
        if usage and sum(usage.values()) >= s["budget"]:
            hit = "blocked-budget"
    if hit:
        kw.update(phase=hit, last_activity=t)
    if kw:
        update(cwd, n, **kw)
    return hit


def tok(n):
    """Short count: 999, 1.0k, 340k, 1.2M."""
    if n < 1000:
        return str(n)
    if n < 1_000_000:
        return f"{n / 1000:.1f}k" if n < 10_000 else f"{n // 1000}k"
    return f"{n / 1_000_000:.1f}M"


TOKEN = re.compile(r"\b(?:gh[pousr]_[A-Za-z0-9]{8,}|github_pat_\w{8,}|sk-[A-Za-z0-9_-]{8,})|\b(Bearer\s+)[A-Za-z0-9._~+/=-]{8,}")
SECRET_REF = re.compile(r"(?<!\w)\.env|\bsecrets/")  # any .env* name; not process.env
SECRET_DIR = re.compile(r"(?<![\w-])secrets(?![\w-])")  # the folder named without a slash: in a command or a search path


def mask(text):
    """text with token-like strings replaced. Everything cw diagnose writes or prints goes through it."""
    return TOKEN.sub(lambda m: (m.group(1) or "") + "[masked]", text)


def transcript_calls(path):
    """(lines, Bash calls, hook messages, secret ids) of one transcript. A call is {id, command, out, exit}; exit is the number
    of its `[exit N]` line, or a failed call's `Exit code N` line; without one (the hook leaves some calls unwrapped), 'error' for a failed call, 0 for another
    and '?' with no result. A call that names .env or secrets/
    loses its command, and the lines with its input or result are replaced, so their content never leaves the transcript."""
    lines, calls, hooks, secret = [], {}, [], set()
    for raw in open(path, errors="replace").read().splitlines():
        try:
            d = json.loads(raw)
            content = (d.get("message") or {}).get("content")
        except (ValueError, AttributeError):
            d, content = {}, None
        blocks = [b for b in content if isinstance(b, dict)] if isinstance(content, list) else []
        for b in blocks:
            if b.get("type") == "tool_use":
                inp = b.get("input") or {}
                if SECRET_REF.search(json.dumps(inp)) or SECRET_DIR.search(f"{inp.get('command', '')} {inp.get('path', '')}"):
                    secret.add(b.get("id"))
                if b.get("name") == "Bash":
                    command = "[withheld: names .env or secrets/]" if b.get("id") in secret else str((b.get("input") or {}).get("command", ""))
                    calls[b.get("id")] = {"id": b.get("id"), "command": command, "out": "", "exit": "?"}
        if any(b.get("id" if b.get("type") == "tool_use" else "tool_use_id") in secret for b in blocks):
            lines.append('{"withheld": "a call that names .env or secrets/, or its result"}')
            for b in blocks:
                if c := calls.get(b.get("tool_use_id")):
                    c["exit"] = "?"
            continue
        lines.append(raw)
        for b in blocks:
            if b.get("type") != "tool_result":
                continue
            out = b.get("content")
            out = "\n".join(str(x.get("text", "")) for x in out if isinstance(x, dict)) if isinstance(out, list) else str(out or "")
            if "hook error" in out or "hook feedback" in out:
                hooks.append(out)
            if c := calls.get(b.get("tool_use_id")):
                m = re.findall(r"^\[exit (\d+)\]$", out, re.M)
                if not m and b.get("is_error"):  # only a failed call's first such line is the tool's own; a command can print one
                    m = re.findall(r"^Exit code (\d+)$", out, re.M)[:1]
                c.update(out=out, exit=m[-1] if m else "error" if b.get("is_error") else "0")
        text = content if isinstance(content, str) else ""
        if "hook feedback" in text or "hook" in str((d.get("attachment") or {}).get("type", "")):
            hooks.append(text or json.dumps(d["attachment"]))
    return lines, list(calls.values()), hooks, secret


def tickets(root):
    return sorted((Path(root) / "docs" / "tickets").glob("[0-9]*-*.md"))


def ticket_title(f):
    return re.sub(r"^#\s*\d+:\s*", "", f.read_text().splitlines()[0])


def issue_of(text):
    m = re.search(r"^Issue:\s*#(\d+)\s*$", text, re.M)
    return m.group(1) if m else None


def issue_body(f):
    """File text without the Issue: line, so writing the line back never looks like a change."""
    text = re.sub(r"^Issue:.*\n", "", f.read_text(), flags=re.M)
    return f"Source of truth: docs/tickets/{f.name} on main. Edit the file, not this issue.\n\n{text}"


GH_AUTH_HELP = ("gh has no usable GitHub token here. Claude Code's sandbox can read gh's token file "
                "(~/.config/gh/hosts.yml) but not the system keyring. Run once in your own shell: "
                "gh auth login --insecure-storage   (or: gh auth logout, then that), then rerun.")


def gh_auth(root):
    """(ok, gh auth status output)."""
    try:
        r = subprocess.run(["gh", "auth", "status"], cwd=root, capture_output=True, text=True)
    except OSError:
        return False, "gh not found"
    return r.returncode == 0, (r.stdout + r.stderr).strip()


TRANSIENT = re.compile(r"HTTP 5\d\d|\b50[234]\b|timed? ?out|timeout|connection (?:reset|refused)|could not resolve|"
                       r"temporarily unavailable|unexpected EOF|TLS handshake|no such host|network is unreachable|"
                       r"rate limit|HTTP 429|too many requests", re.I)


def transient(text):
    """Does this gh error look like GitHub or the network being down for a while (not a token or usage problem)?"""
    return bool(TRANSIENT.search(text or ""))


def gh_wait():
    """Seconds a passing GitHub or network error is waited out before cw gives up (CW_GH_WAIT; default 120)."""
    return float(os.environ.get("CW_GH_WAIT", 120))


def need_gh(root):
    """Exit with GH_AUTH_HELP when gh cannot authenticate (before anything is pushed or created). A passing GitHub or network
    error is retried for gh_wait() seconds, then reported as such: it is not a missing token (sim-run)."""
    end, delay = time.time() + gh_wait(), 1.0
    while True:
        ok, out = gh_auth(root)
        if ok:
            return
        last = out.splitlines()[-1] if out else ""
        if not transient(out):
            sys.exit("cw: " + GH_AUTH_HELP + ("\n" + last if last else ""))
        if time.time() >= end:
            sys.exit(f"cw: GitHub is unreachable ({last}); nothing was pushed or created. Retry later.")
        time.sleep(min(delay, max(0.0, end - time.time())))
        delay = min(delay * 2, 15)


def push(root, branch, sha=None):
    """git push without -u: setting upstream writes .git/config, which the sandbox write-protects.
    With `sha`, that exact commit goes to refs/heads/<branch>, whatever the branch ref is by then."""
    src = sha or branch
    return subprocess.run(["git", "push", "origin", f"{src}:refs/heads/{branch}" if sha else f"{src}:{branch}"], cwd=root).returncode


def gh_json(args, root, default):
    rc, out = sh(["gh"] + args, root)
    try:
        return json.loads(out) if rc == 0 else default
    except ValueError:
        return default


def run_in(args, cwd, stdin):
    r = subprocess.run(args, cwd=cwd, input=stdin, capture_output=True, text=True)
    return r.returncode, r.stdout.strip()


def is_merged(root, n):
    """A merged ticket/NNN PR (any of several) or phase=merged in the state file. A failed lookup is not merged."""
    try:
        if load(root, n).get("phase") == "merged":
            return True
    except OSError:  # state dir missing and not creatable: fall back to GitHub
        pass
    return bool(
        gh_json(["pr", "list", "--head", f"ticket/{n}", "--state", "merged", "--json", "number", "--limit", "1"], root, []))


def close_if_merged(root, n, num):
    """Close ticket n's issue #num when its PR merged but the issue is still open: a PR merged by GitHub's
    Actions bot (auto-merge with GITHUB_TOKEN) does not close its "Closes #N" issue. Returns a line, or None."""
    if not num or not is_merged(root, n):
        return None
    view = gh_json(["issue", "view", num, "--json", "state"], root, {})
    if view.get("state") != "OPEN":
        return None
    rc = sh(["gh", "issue", "close", num, "--comment", f"Ticket {n}'s PR merged (closed by cw)."], root)[0]
    return f"{n}: close #{num} failed" if rc else f"{n}: closed #{num} (merged)"


def sync_issues(root):
    """Create or update one GitHub issue per ticket file. Returns one line per ticket."""
    have = {x["name"] for x in gh_json(["label", "list", "--json", "name", "--limit", "200"], root, [])}
    lines = []
    for f in tickets(root):
        n, text = f.name.split("-", 1)[0], f.read_text()
        builder = (re.search(r"^Builder:\s*(\w+)", text, re.M) or [None, "claude"])[1]
        labels = ["ticket", f"builder:{builder}"]
        for lab in labels:
            if lab not in have:
                sh(["gh", "label", "create", lab], root)
                have.add(lab)
        body, num = issue_body(f), issue_of(text)
        if num is None and is_merged(root, n):
            lines.append(f"{n}: skipped (merged)")
        elif num is None:
            rc, out = run_in(["gh", "issue", "create", "--title", f"{n}: {ticket_title(f)}", "--body-file", "-",
                              "--label", labels[0], "--label", labels[1]], root, body)
            num = out.rstrip("/").rsplit("/", 1)[-1] if rc == 0 else None
            if not num or not num.isdigit():
                lines.append(f"{n}: issue create failed")
                continue
            out_lines = text.splitlines(keepends=True)
            at = next((i for i, ln in enumerate(out_lines) if ln.startswith("Effort:")),
                      next((i for i, ln in enumerate(out_lines) if ln.startswith("Builder:")), 0))
            out_lines.insert(at + 1, f"Issue: #{num}\n")
            f.write_text("".join(out_lines))
            lines.append(f"{n}: created #{num}")
        else:
            view = gh_json(["issue", "view", num, "--json", "title,body"], root, {})
            cur, title = view.get("body"), f"{n}: {ticket_title(f)}"
            if cur is None:
                lines.append(f"{n}: #{num} unreadable")
            elif view.get("title") != title or cur.strip() != body.strip():
                retitle = view.get("title") != title
                args = ["gh", "issue", "edit", num] + (["--title", title] if retitle else []) \
                    + (["--body-file", "-"] if cur.strip() != body.strip() else [])
                rc = run_in(args, root, body)[0]  # one call: title and body change together or not at all
                lines.append(f"{n}: #{num} edit failed" if rc else f"{n}: {'retitled' if retitle else 'updated'} #{num}")
            else:
                lines.append(f"{n}: ok #{num}")
            closed = close_if_merged(root, n, num)
            if closed:
                lines.append(closed)
    return lines


def next_step(root):
    step, new = _next_step(root), stale_version()
    return step + (f"\nThis cw is {running_version()}; {new} is installed. Run `cw doctor`." if new else "")


def _next_step(root):
    """The single next step, from files and gh. Order is fixed; first match wins."""
    root = Path(root)
    if not list((root / "docs" / "specs").glob("*.md")):
        return "Next: `/code:grill-with-docs`, then `/code:to-spec`."
    ts = tickets(root)
    if not ts:
        return "Next: `/code:tickets` in a new session."
    docs = [p for p in gh_json(["pr", "list", "--state", "open", "--json", "number,headRefName"], root, [])
            if p.get("headRefName", "").startswith("tickets/")]
    if docs:
        return f"Next: merge the spec and tickets PR #{docs[0]['number']}."
    prs = {f.name.split("-", 1)[0]: pr_of(root, f.name.split("-", 1)[0]) for f in ts}
    wt = lambda n: (root / ".worktrees" / f"ticket-{n}").exists()
    merged = lambda n: bool(prs.get(n)) and prs[n]["state"] == "MERGED"
    start = []
    for f in ts:
        n = f.name.split("-", 1)[0]
        m = re.search(r"^Blocked by:\s*(.*)$", f.read_text(), re.M)
        blockers = re.findall(r"\d+", m.group(1)) if m else []
        if not prs[n] and not wt(n) and all(merged(b.zfill(3)) for b in blockers):
            start.append(f"`cw start {n}`")
    if start:
        return "Next: " + ", ".join(start) + "."
    open_prs = [p["number"] for p in prs.values() if p and p["state"] == "OPEN"]
    if open_prs:
        return "Next: " + "; ".join(f"review and merge PR #{n}" for n in open_prs) + ", then `cw next`."
    if any(merged(n) and wt(n) for n in prs):
        return "Next: `cw clean`."
    if all(merged(n) for n in prs):
        return "Next: `/code:retro`."
    return "Next: tickets are in progress; watch them with `cw watch`."
