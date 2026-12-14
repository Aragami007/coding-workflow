#!/usr/bin/env python3
"""Hook entry point: hook.py <event>. Reads provider hook JSON on stdin.
Acts only inside .worktrees/ticket-NNN worktrees, except the read guard
and the pre-bash deny rules, which apply in every repo."""
import json, os, re, subprocess, sys, uuid
from pathlib import Path
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cwlib as L
import providers as P

BIG = 50 * 1024
LOCKS = ("package-lock.json", "yarn.lock", "pnpm-lock.yaml", "uv.lock", "poetry.lock",
         "Cargo.lock", "Gemfile.lock", "bun.lockb", "composer.lock", "go.sum")
DEPDIRS = ("node_modules", ".venv", "venv", "site-packages", "dist", "__pycache__")
# merge and push-to-main, at any command start, with or without the rtk prefix (rtk proxy runs the raw command)
DENY = re.compile(r"(^|[;&|(\n])\s*(rtk\s+(proxy\s+)?)?(gh pr merge|git push\b[^;&|\n]*\bmain\b)")
# a cw pr|review|issues|restack|ci|sync|hold|codex call: python3 <...cw|$CW...> or a bare cw, at a command start (after rtk too)
CW_CALL = re.compile(r"""(?:^|[;&|(\n])\s*(?:rtk\s+)?(?:python3?\s+["']?[^\s"']*(?:/cw|\$\{?\w*CW\w*\}?|\bcw)["']?|cw)\s+(pr|review|issues|restack|ci|sync|hold|codex)\b([^;&|<>\n]*)""", re.I)
# the one form the sandbox exclusion matches: nothing but the call itself
CW_CANON = re.compile(r'^(?:rtk )?python3 "[^"$`]+/scripts/cw" (?:pr|review|issues|restack|ci|sync|hold|codex)(?: [^;&|<>$`()\n]*)?$')
PIPE_TRIM = re.compile(r"(?<!\|)\|(?!\|)\s*(?:rtk\s+)?(?:head|tail)\b(?:[^|;&\n]|2>&1)*$")
# the one command a session past its limit may still run: cw status, with nothing chained or redirected
STATUS_CALL = re.compile(r"""^(?:rtk )?(?:python3? )?(?:"[^"$`]*/cw"|[^\s"'$`;&|<>()]*\bcw) status(?: [^;&|<>$`()\n]*)?$""")


def stop_file(cwd, n):
    return Path(L.state_dir(cwd)) / f"{n}.stop.md"


def limit_msg(cwd, n, phase):
    what = "time limit" if phase == "blocked-timeout" else "token budget"
    return (f"Ticket {n} is {phase}: it passed its {what}. Stop the work now. With the Write or write_file tool, write one paragraph on "
            f"where the ticket stands to {stop_file(cwd, n)}, then end your turn. Only `cw status` and that file are "
            f"allowed. The user resumes with `cw start {n} --extend <minutes|tokens>`.")


def limit_gate(prov, ne, cwd, n):
    """Deny a tool call of any kind once the ticket is past its time limit or token budget."""
    kind = ne["tool_kind"]
    # an allowed call records nothing: the first denied call, or Stop, records the block and asks for the summary
    if kind == "shell" and STATUS_CALL.match(ne["command"].strip()):
        return
    if kind in ("read", "edit") and Path(ne["file_path"]).resolve() == stop_file(cwd, n).resolve():
        return
    hit = L.limit_hit(cwd, n, ne["transcript_path"])
    if hit:
        prov.format_block(ne["event"], limit_msg(cwd, n, hit))


def unquote_seps(cmd):
    """Blank command separators inside quotes, so a grep pattern such as "a\\|cw issues" is not read as a pipe into cw."""
    out, q, esc = [], None, False
    for ch in cmd:
        if esc:
            esc = False
            if q and ch in ";&|(\n":
                ch = " "
        elif ch == "\\" and q != "'":
            esc = True
        elif q and ch == q:
            q = None
        elif not q and ch in "'\"":
            q = ch
        elif q and ch in ";&|(\n":
            ch = " "
        out.append(ch)
    return "".join(out)


WAIT_TYPES = ("permission_prompt", "elicitation_dialog", "agent_needs_input")  # Claude asks and waits for an answer


def waiting(cwd, n, ev, ne):
    """Notification/Stop: mark ticket n waiting (a prompt, a question, or idle at the prompt before its PR: the build stopped) and
    send '<n> waiting' once; the next tool call (after) or prompt clears it. The message text never leaves: ntfy is public."""
    s = L.load(cwd, n)
    if ev == "prompt" and ne.get("invocation_num") not in (0, None):
        return  # Antigravity PreInvocation fires before every model call; only clear on user turn start (0)
    if ev not in ("notification", "stop"):
        if s.get("waiting") or s.get("idle_at"):
            L.update(cwd, n, waiting=None, idle_at=None)
        return
    kind = "idle_prompt" if ev == "stop" else ne["notification_type"]
    ph = L.build_phase(s) or ""
    if kind == "idle_prompt" and not s.get("idle_at"):  # idle at any phase: cw sync may merge into its worktree
        L.update(cwd, n, idle_at=L.now())
    if s.get("waiting") or ph == "merged" or s.get("phase", "").startswith("blocked-"):
        return  # told once; a blocked or merged ticket has had its own message
    if kind in WAIT_TYPES or (kind == "idle_prompt" and ph not in L.PR_LATE):  # idle with a PR open: the build is done
        L.update(cwd, n, waiting=kind)
        try:
            L.send(f"{n} waiting", s.get("tmux"), s.get("tmux_pane"), f"{n}!", L.state_dir(cwd).parents[2] / ".worktrees" / f"ticket-{n}")
        except Exception as e:  # a notification never stops a session
            print(f"cw: notify failed: {e}", file=sys.stderr)


_LAST_PROV = None


def main():
    global _LAST_PROV
    ev = sys.argv[1]
    d = json.load(sys.stdin) if not sys.stdin.isatty() else {}
    prov = P.get(P.detect_hook_provider(d))
    _LAST_PROV = prov
    ne = prov.normalize_hook(ev, d)
    cwd = ne["cwd"]
    t = L.ticket_of(cwd)

    def allow():
        out = prov.format_allow(ev)
        if out is not None:
            print(out)

    if ev == "limit":  # its own PreToolUse hook, for every tool: the hooks of the other events cannot skip or repeat it
        if t:
            try:
                limit_gate(prov, ne, cwd, t[0])
            finally:  # the gate's own block, also when it denies the call
                L.notify(cwd, t[0])
        allow()
        return

    if ev in ("notification", "after", "prompt"):  # a session that waits for you; ticket worktrees only
        if t:
            waiting(cwd, t[0], ev, ne)
        allow()
        return

    if ev == "read-guard":  # applies in every repo
        p = ne["file_path"]
        parts = Path(p).parts
        if Path(p).name in LOCKS or any(x in DEPDIRS for x in parts):
            prov.format_block(ev, f"Read refused: {p} is a lockfile or dependency folder.")
        try:
            if os.path.getsize(p) > BIG and not ne["has_range"]:
                prov.format_block(ev, f"Read refused: {p} is over 50 KB. Read it with offset and limit.")
        except OSError:
            pass
        allow()
        return

    if ev == "pre-bash" and DENY.search(ne["command"]):  # every repo, on the original text
        prov.format_block(ev, "Denied: merging and pushing to main are yours to do.")

    cmd0 = ne["command"].strip()
    if ev == "pre-bash" and not CW_CANON.match(cmd0) and CW_CALL.search(unquote_seps(cmd0)):  # every repo
        m = CW_CALL.search(unquote_seps(cmd0))
        root_cw = os.path.join(os.path.dirname(os.path.abspath(__file__)), "cw")
        prov.format_block(ev, "cw must run as its own Bash call, exactly like this (the sandbox exclusion matches the whole command):\n"
                          f'python3 "{root_cw}" {m.group(1)}' + (f" {m.group(2).strip()}" if m.group(2).strip() else ""))

    if not t:
        allow()
        return  # everything below is ticket-worktree only
    n, root, main_root = t
    if ev in ("pre-bash", "post-edit", "stop"):  # hooks run outside the sandbox, so the send can leave it
        L.notify(cwd, n)

    if ev == "session-start":
        s = L.load(cwd, n)
        ts = L.transcripts_of(s)
        tp = ne["transcript_path"]
        kw = {"transcripts": ts + [tp]} if tp and tp not in ts else {}
        L.update(cwd, n, claimed=True, pid=os.getppid(), started=L.now(), last_activity=L.now(),
                 branch=L.sh(["git", "branch", "--show-current"], root)[1],
                 worktree=str(root), builder=s.get("builder", prov.DEFAULT_BUILDER),
                 tmux=os.environ.get("TMUX"), tmux_pane=os.environ.get("TMUX_PANE"), **kw)
        allow()
    elif ev == "pre-edit":
        p = Path(ne["file_path"]).resolve()
        root_r = root.resolve()
        sd = L.state_dir(cwd)
        if sd and p in ((sd / f"{n}.pr.md").resolve(), stop_file(cwd, n).resolve()):
            allow()
            return  # the PR body (cw pr reads it) and the stop summary: the files outside the worktree that the session writes
        if not p.is_relative_to(root_r):
            if p.is_relative_to(main_root.resolve()):
                prov.format_block(ev, f"Edit refused: {p} is outside worktree {root}. Build only in ticket-{n}'s worktree.")
            allow()
            return
        pats = L.may_edit(root, n)
        rel = str(p.relative_to(root_r))
        if pats is not None and not L.allowed(rel, pats, n, root):
            L.update(cwd, n, outside=sorted(set(L.load(cwd, n).get("outside", [])) | {rel}))
            prov.format_block(ev, f"Scope guard: {rel} is not in ticket {n}'s 'May edit' list.")
        allow()
    elif ev == "post-edit":
        p = ne["file_path"]
        if p and Path(p).resolve() == stop_file(cwd, n).resolve():
            allow()
            return  # the stop summary is not work: no check, nothing recorded
        s = L.load(cwd, n)
        files = sorted(set(s.get("files", [])) | {p})
        ts = L.transcripts_of(s)
        tp = ne["transcript_path"]
        L.update(cwd, n, last_activity=L.now(), files=files, transcripts=ts + [tp] if tp and tp not in ts else ts)
        r = run_check(root, "fast", p, capture=True)
        if r and r.returncode:
            prov.format_post_edit_fail((r.stderr or r.stdout).strip(), ne["tool_result"])
            return
        allow()
    elif ev == "stop":
        phase = L.load(cwd, n).get("phase", "")
        if phase.startswith("blocked-"):
            if prov.NAME == "antigravity" and ne["fully_idle"] is not False:
                waiting(cwd, n, "stop", ne)
            allow()
            return  # the build stopped on purpose; the user decides the next move
        if phase not in ("ci-pass", "merged"):  # a finished ticket has nothing left to stop
            hit = L.limit_hit(cwd, n, ne["transcript_path"], recount=True)
            if hit:
                prov.format_block(ev, limit_msg(cwd, n, hit))  # once: the next Stop sees blocked-* and goes through
        try:
            out = scope_violations(root, n)
        except L.NoBase as e:
            L.update(cwd, n, check="fail", first_fail="scope")
            prov.format_block(ev, str(e))
        if out:
            L.update(cwd, n, outside=out, check="fail", first_fail="scope")
            prov.format_block(ev, f"Scope guard: {len(out)} changed file(s) outside ticket {n}'s 'May edit': " + ", ".join(out[:5]))
        r = run_check(root, "full", None, capture=True)
        s = L.load(cwd, n)
        if r and r.returncode:
            line = next((x for x in (r.stderr + r.stdout).splitlines() if x.strip()), "check failed")
            fails = s.get("fails", 0) + 1
            L.update(cwd, n, check="fail", fails=fails, first_fail=line, last_activity=L.now())
            if fails >= 3:
                subprocess.run(["notify-send", f"ticket {n}: 3 check failures", line],
                               capture_output=True) if which("notify-send") else None
            prov.format_block(ev, (r.stderr or r.stdout).strip()[:2000] or "check failed")
        L.update(cwd, n, check="pass", fails=0, first_fail="", last_activity=L.now())
        if prov.NAME == "antigravity" and ne["fully_idle"] is not False:
            waiting(cwd, n, "stop", ne)
        allow()
    elif ev == "pre-bash":
        cmd = ne["command"]
        if CW_CANON.match(cmd0):
            allow()
            return  # unwrapped, so the sandbox exclusion matches
        if PIPE_TRIM.search(cmd.rstrip()):
            prov.format_block(ev, "Output is already trimmed and the exit code reported; run it without the pipe.")
        if "#nolog" in cmd or len(cmd) > 4000 or prov.is_excluded_cmd(root, cmd):
            allow()
            return  # wrapping would hide the command from sandbox excludedCommands matching
        call = re.sub(r"\W", "", ne["tool_use_id"] or "") or uuid.uuid4().hex[:8]  # no shell metacharacters in the log name
        log = Path(L.state_dir(cwd)) / f"{n}.{call}.log"
        wrapped = (f"( {cmd}\n) > {log} 2>&1; rc=$?; n=$(wc -l < {log}); "
                   f"if [ \"$n\" -le 30 ]; then cat {log}; "
                   f"else grep -inE 'error|fail|traceback|assert' {log} | head -20; tail -n 15 {log}; echo \"[full log: {log}]\"; fi; "
                   f"echo \"[exit $rc]\"; exit $rc")
        prov.format_rewrite_cmd(ne["tool_input"], wrapped)


def scope_violations(root, n):
    """Backstop for the pre-edit guard: sees changes made by Bash or Codex too.
    No usable May edit list means no check; a missing review base raises NoBase."""
    pats = L.may_edit(root, n)
    if not pats:
        return []
    start = L.review_base(root, n)
    tracked = L.sh(["git", "diff", "--name-only", start], root)[1].splitlines()
    new = L.sh(["git", "ls-files", "--others", "--exclude-standard"], root)[1].splitlines()
    # The sandbox leaves empty mount-point files for the paths it protects (.zshrc, .mcp.json,
    # .claude/agents, .claude/launch.json ...). Ignore an untracked file when it is empty and its
    # path has a dot component; real work outside May edit is never an empty file in a dot folder.
    new = [f for f in new if not (any(part.startswith(".") for part in Path(f).parts)
                                  and (root / f).is_file() and (root / f).stat().st_size == 0)]
    return sorted({f for f in tracked + new if not L.allowed(f, pats, n, root) and not version_only(root, start, f)})


def version_only(root, start, f):
    """cw pr sets the version, so a plugin.json that differs from the base only in its version is in scope."""
    if f != ".claude-plugin/plugin.json":
        return False
    try:
        return L.version_only(L.sh(["git", "show", f"{start}:{f}"], root)[1], (root / f).read_text())
    except OSError:
        return False


def excluded(root, cmd):
    return P.get("claude").is_excluded_cmd(root, cmd)


def which(x):
    from shutil import which as w
    return w(x)


def run_check(root, mode, path, capture=False):
    script = os.path.join(os.path.dirname(os.path.abspath(__file__)), "run-check.sh")
    args = ["bash", script, mode] + ([path] if path else [])
    r = subprocess.run(args, cwd=root, capture_output=True, text=True)
    if capture:
        return r
    if r.returncode:  # post-edit: surface failure to Claude on stderr
        print((r.stderr or r.stdout).strip()[:1500], file=sys.stderr)
        sys.exit(2)


if __name__ == "__main__":
    try:
        main()
    except SystemExit:
        raise
    except Exception as e:  # a crashing hook must still block a stop, never fail open
        ev = sys.argv[1] if len(sys.argv) > 1 else ""
        if _LAST_PROV and _LAST_PROV.NAME == "antigravity" and ev in ("stop", "limit", "pre-edit", "read-guard", "pre-bash"):
            _LAST_PROV.format_block(ev, f"hook crashed: {e}")
        if ev == "stop":
            print(f"hook crashed: {e}", file=sys.stderr)
            sys.exit(2)
        print(f"hook error: {e}", file=sys.stderr)
