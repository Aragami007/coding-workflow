"""Claude Code provider for coding-workflow. Standard library only."""
import json, os, re, shlex, shutil, subprocess, sys, tempfile
from pathlib import Path

NAME = "claude"
VALID_BUILDERS = ("claude", "codex")
DEFAULT_BUILDER = "claude"
SUPPORTS_ADVISOR = True
SUPPORTS_BUDGET = True
SUPPORTS_SANDBOX_PROBE = True

USAGE_KEYS = (
    ("input", "input_tokens"),
    ("output", "output_tokens"),
    ("cache_write", "cache_creation_input_tokens"),
    ("cache_read", "cache_read_input_tokens"),
)

SECRET_REF = re.compile(r"(?<!\w)\.env|\bsecrets/")
SECRET_DIR = re.compile(r"(?<![\w-])secrets(?![\w-])")
_NESTED_ENV = ("CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SSE_PORT")


def skill_ref(name):
    return f"/code:{name}"


def strip_env(env, *, for_start=False):
    if for_start:
        return {k: v for k, v in env.items() if k != "CLAUDE_CODE_EFFORT_LEVEL"}
    return {k: v for k, v in env.items() if k not in _NESTED_ENV}


def pre_start_checks(n, builder):
    if builder == "claude":
        for var in ("CLAUDE_CODE_DISABLE_ADVISOR_TOOL", "DISABLE_TELEMETRY", "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"):
            if os.environ.get(var):
                return f"cw: {var} is set; it disables the advisor. Unset it to build ticket {n} with Claude."
    return None


def session_cmd(n, root, wt, builder, effort, flags, resume, env):
    advisor = "opus" if builder == "claude" else None
    clean_env = strip_env(env, for_start=True)
    cmd = ["claude", "--model", "sonnet", "--effort", effort] + (["--advisor", advisor] if advisor else [])
    prompt = " ".join([f"/code:build {n}", *flags, *(["--resume-ci"] if resume else [])])
    return "claude", cmd + [prompt], clean_env, advisor


def review_cmd(wt, n, base, focus, tip, prev, rules, model, tmpdir, prompt, root=None):
    clean_env = strip_env(os.environ, for_start=False)
    cmd = [
        "claude", "-p", "--model", model, "--append-system-prompt", rules,
        "--tools", "Read,Grep,Glob", "--allowedTools", "Read,Grep,Glob",
        "--add-dir", str(wt), "--strict-mcp-config", "--disable-slash-commands",
        "--no-session-persistence",
    ]
    return cmd, clean_env, prompt


def version_cmd():
    return ["claude", "--version"]


def cli_version(sh_fn):
    try:
        rc, out = sh_fn(version_cmd())
    except OSError:
        return None
    return out.split()[0] if rc == 0 and out else None


def newest_installed(ver_key):
    cache = Path(os.environ.get("CW_PLUGIN_CACHE") or Path.home() / ".claude/plugins/cache/coding-workflow/code")
    found = [d for d in cache.glob("[0-9]*.[0-9]*.[0-9]*") if (d / "scripts/cw").is_file()]
    return max(((d.name, d) for d in found), key=lambda x: ver_key(x[0]), default=None)


def normalize_hook(ev, d):
    ti = d.get("tool_input") or {}
    tool = d.get("tool_name") or ""
    if tool == "Bash":
        kind = "shell"
    elif tool == "Read":
        kind = "read"
    elif tool in ("Edit", "Write", "MultiEdit"):
        kind = "edit"
    else:
        kind = "other" if tool else None
    return {
        "provider": NAME,
        "event": ev,
        "cwd": d.get("cwd") or os.getcwd(),
        "tool_kind": kind,
        "tool_name": tool,
        "tool_input": ti,
        "command": ti.get("command", ""),
        "file_path": ti.get("file_path", ""),
        "has_range": bool(ti.get("limit") or ti.get("offset")),
        "tool_use_id": d.get("tool_use_id"),
        "transcript_path": d.get("transcript_path"),
        "notification_type": d.get("notification_type") or "",
        "continuation_active": False,
        "fully_idle": True,
        "invocation_num": 0,
        "tool_result": "",
        "raw": d,
    }


def format_block(ev, msg):
    print(msg, file=sys.stderr)
    sys.exit(2)


def format_rewrite_cmd(ti, wrapped_cmd):
    print(json.dumps({
        "hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": "allow",
            "updatedInput": {**ti, "command": wrapped_cmd},
        }
    }))


def format_post_edit_fail(msg, orig_result=""):
    print(msg.strip()[:1500], file=sys.stderr)
    sys.exit(2)


def format_allow(ev):
    return None


def is_excluded_cmd(root, cmd):
    import fnmatch
    try:
        pats = json.loads((Path(root) / ".claude" / "settings.json").read_text())["sandbox"]["excludedCommands"]
    except Exception:
        return False
    c = cmd.strip()
    return any(fnmatch.fnmatch(x, p) for p in pats for x in (c, c.replace('"', "")))


def advisor_calls(path):
    """Count advisor calls in a transcript: distinct server_tool_use blocks named advisor."""
    if not path:
        return 0
    seen = set()
    try:
        with open(path, "rb") as f:
            for raw in f:
                if b'"advisor"' not in raw or b'"server_tool_use"' not in raw:
                    continue
                try:
                    content = (json.loads(raw.decode()).get("message") or {}).get("content") or []
                except (ValueError, AttributeError):
                    continue
                if isinstance(content, list):
                    seen |= {
                        b["id"] for b in content
                        if isinstance(b, dict) and b.get("id")
                        and b.get("type") == "server_tool_use" and b.get("name") == "advisor"
                    }
    except OSError:
        return 0
    return len(seen)


def usage_total(paths):
    """Token counts over Claude transcript paths, or None when none can be read."""
    seen, readable = {}, False
    for path in paths:
        try:
            with open(path, "rb") as f:
                for raw in f:
                    if b'"usage"' not in raw:
                        continue
                    try:
                        m = json.loads(raw.decode()).get("message", {})
                        if m.get("id") and isinstance(m.get("usage"), dict):
                            seen[m["id"]] = m["usage"]
                    except (ValueError, AttributeError):
                        continue
            readable = True
        except (OSError, TypeError):
            continue
    return {k: sum(u.get(f) or 0 for u in seen.values()) for k, f in USAGE_KEYS} if readable else None


def transcript_calls(path):
    """(lines, Bash calls, hook messages, secret ids) of one Claude transcript."""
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
                if not m and b.get("is_error"):
                    m = re.findall(r"^Exit code (\d+)$", out, re.M)[:1]
                c.update(out=out, exit=m[-1] if m else "error" if b.get("is_error") else "0")
        text = content if isinstance(content, str) else ""
        if "hook feedback" in text or "hook" in str((d.get("attachment") or {}).get("type", "")):
            hooks.append(text or json.dumps(d["attachment"]))
    return lines, list(calls.values()), hooks, secret


def transcripts(s, wt, transcripts_of_fn):
    home = Path(os.environ.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude")
    found = [Path(x) for x in transcripts_of_fn(s)] + list((home / "projects" / re.sub(r"[^A-Za-z0-9]", "-", str(wt))).glob("*.jsonl"))
    return sorted({x for x in found if x.is_file()}, key=lambda x: x.stat().st_mtime)


def transcript_modes(lines):
    return {m for ln in lines for m in re.findall(r'"permissionMode"\s*:\s*"(\w[\w-]*)"', ln)}


def settings_paths(root, wt):
    home = Path(os.environ.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude")
    return [
        Path("/etc/claude-code/managed-settings.json"),
        home / "settings.json",
        *(d / ".claude" / x for d in (Path(root), wt) for x in ("settings.json", "settings.local.json")),
    ]


def settings_keys():
    return ("sandbox", "permissions")


def launch_flag_names():
    return ("--permission-mode", "--dangerously-skip-permissions", "--allow-dangerously-skip-permissions", "--settings",
            "--allowedTools", "--disallowedTools")


def settings_missing(root, templates_dir):
    try:
        tpl = json.loads((Path(templates_dir) / "settings.json").read_text())
    except (OSError, ValueError):
        return 0
    sp = Path(root) / ".claude" / "settings.json"
    if not sp.exists():
        cur = {}
    else:
        try:
            cur = json.loads(sp.read_text())
        except (OSError, ValueError):
            return None

    def count(c, t):
        n = 0
        for k, v in t.items():
            have = c.get(k) if isinstance(c, dict) else None
            if isinstance(v, dict):
                n += count(have if isinstance(have, dict) else {}, v)
            elif isinstance(v, list):
                n += sum(1 for x in v if not isinstance(have, list) or x not in have)
            elif not isinstance(c, dict) or k not in c:
                n += 1
        return n

    return count(cur, tpl)


def setup_install(root, templates_dir, refresh, put_fn, sh_fn, added):
    put_fn(templates_dir / "CLAUDE.md", "CLAUDE.md")

    def merge(dst, src, path=""):
        out = []
        for k, v in src.items():
            if isinstance(v, dict):
                out += merge(dst.setdefault(k, {}), v, f"{path}{k}.")
            elif isinstance(v, list):
                cur_l = dst.setdefault(k, [])
                for x in v:
                    if x not in cur_l:
                        cur_l.append(x)
                        out.append(f"{path}{k}: {x}")
            elif k not in dst:
                dst[k] = v
                out.append(f"{path}{k}={json.dumps(v)}")
        return out

    sp = root / ".claude" / "settings.json"
    cur = json.loads(sp.read_text()) if sp.exists() else {}
    entries = merge(cur, json.loads((templates_dir / "settings.json").read_text()))
    if entries:
        sp.parent.mkdir(exist_ok=True)
        sp.write_text(json.dumps(cur, indent=2) + "\n")
        added.append(".claude/settings.json (merged)")
    return entries


def setup_summary(sh_fn):
    rc, out = sh_fn("codex", "--version")
    print("codex installed:", "yes " + out.strip() if rc == 0 else "NO (npm i -g @openai/codex)")
    if rc == 0:
        rc, out = sh_fn("codex", "login", "status")
        print("codex login:", "ok" if rc == 0 else "NOT logged in (codex login)")
    rc, out = sh_fn("claude", "plugin", "list")
    print("codex plugin:", "present" if "codex" in out else "missing (/plugin install codex@openai-codex)")


def doctor_checks(root, run_ver, new, ver_key, templates_dir, codex_companion, sh_fn, probed_path):
    rows = [
        (bool(new) and ver_key(run_ver) >= ver_key(new[0]),
         f"plugin version: cw runs from {run_ver}; newest installed is {new[0] if new else 'none; install the code plugin (/plugin install code@coding-workflow)'}"),
    ]
    miss = settings_missing(root, templates_dir)
    settings_row = (
        miss == 0,
        "settings: " + ("match the template" if miss == 0 else f"{root}/.claude/settings.json is not valid JSON; fix it, then run setup.py --refresh" if miss is None
                        else f"lack {miss} template entries; in {root} run: python3 <plugin dir>/scripts/setup.py --refresh"),
    )
    opt = [
        "ok   codex plugin: found" if codex_companion else
        "--   codex plugin: not installed; optional, needed only for Builder: codex or --cross-vendor (/plugin install codex@openai-codex)",
    ]
    notes = []
    version = cli_version(sh_fn)
    try:
        probed = probed_path.read_text().strip()
    except OSError:
        probed = "none"
    if version and version != probed:
        notes.append(f"note Claude Code is {version}; the sandbox was last probed with {probed}. Run: cw doctor --sandbox")
    return rows, settings_row, opt, notes
