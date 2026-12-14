"""Antigravity CLI (`agy`) provider for coding-workflow. Standard library only."""
import json, os, re, subprocess, sys
from pathlib import Path

NAME = "antigravity"
VALID_BUILDERS = ("antigravity",)
DEFAULT_BUILDER = "antigravity"
DEFAULT_MODEL = "gemini-4-hydrogen"
SUPPORTS_ADVISOR = False
SUPPORTS_BUDGET = True
SUPPORTS_SANDBOX_PROBE = False

SECRET_REF = re.compile(r"(?<!\w)\.env|\bsecrets/")
SECRET_DIR = re.compile(r"(?<![\w-])secrets(?![\w-])")
_TIER_SUFFIX = re.compile(r"-(?:low|medium|high|xhigh|max)$")


def skill_ref(name):
    return f"/{name}"


def strip_env(env, *, for_start=False):
    return {k: v for k, v in env.items() if not k.startswith("ANTIGRAVITY_")}


def pre_start_checks(n, builder):
    return None


def _repo_config(root):
    try:
        d = json.loads((Path(root) / ".code" / "config.json").read_text())
        return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        return {}


def _git_common_dir(root):
    r = subprocess.run(["git", "rev-parse", "--path-format=absolute", "--git-common-dir"],
                       cwd=root, capture_output=True, text=True)
    return Path(r.stdout.strip()) if r.returncode == 0 and r.stdout.strip() else (Path(root) / ".git").resolve()


def _base_settings(root, templates_dir):
    for p in (Path(root) / ".code" / "antigravity-settings.json", Path(templates_dir) / "antigravity-settings.json"):
        try:
            d = json.loads(p.read_text())
            if isinstance(d, dict):
                return d
        except (OSError, ValueError):
            continue
    return {"enableTerminalSandbox": True, "toolPermission": "proceed-in-sandbox", "agentMode": "accept-edits", "permissions": {"deny": [], "allow": []}}


def session_cmd(n, root, wt, builder, effort, flags, resume, env):
    cfg = _repo_config(root)
    model = cfg.get("model") or os.environ.get("CW_AGY_MODEL") or DEFAULT_MODEL
    clean_env = strip_env(env, for_start=True)
    gdir = _git_common_dir(root)
    sdir = gdir / "coding-workflow" / "state"
    sdir.mkdir(parents=True, exist_ok=True)
    tpl_dir = Path(__file__).resolve().parent.parent.parent / "templates"
    settings = _base_settings(root, tpl_dir)
    trusted = list(settings.get("trustedWorkspaces") or [])
    for p in (str(wt), str(Path(wt).resolve())):
        if p not in trusted:
            trusted.append(p)
    settings["trustedWorkspaces"] = trusted
    perms = settings.setdefault("permissions", {})
    allow = list(perms.get("allow") or [])
    git_rule = f"write_file({gdir})"
    if git_rule not in allow:
        allow.append(git_rule)
    perms["allow"] = allow
    agy_dir = sdir / "agy"
    agy_dir.mkdir(parents=True, exist_ok=True)
    settings_path = agy_dir / f"{n}.json"
    settings_path.write_text(json.dumps(settings, indent=2) + "\n")
    effort_args = [] if _TIER_SUFFIX.search(model) else ["--effort", effort]
    prompt = " ".join([f"/build {n}", *flags, *(["--resume-ci"] if resume else [])])
    cmd = ["agy", "--model", model, *effort_args, "--sandbox", "--settings", str(settings_path), "-i", prompt]
    return "agy", cmd, clean_env, None


def review_cmd(wt, n, base, focus, tip, prev, rules, model, tmpdir, prompt, root=None):
    cfg = _repo_config(root) if root else {}
    rev_model = cfg.get("review_model") or cfg.get("model") or os.environ.get("CW_AGY_MODEL") or DEFAULT_MODEL
    clean_env = strip_env(os.environ, for_start=False)
    agent_dir = Path(tmpdir) / ".agents" / "agents"
    agent_dir.mkdir(parents=True, exist_ok=True)
    (agent_dir / "cw-reviewer.md").write_text(
        "---\n"
        "name: cw-reviewer\n"
        "description: Read-only code and spec compliance reviewer.\n"
        "mainAgent: true\n"
        "subagent: false\n"
        "tools:\n"
        "  - read_file\n"
        "---\n\n"
        + rules + "\n"
    )
    rev_settings = Path(tmpdir) / "review-settings.json"
    rev_settings.write_text(json.dumps({
        "agentMode": "accept-edits",
        "trustedWorkspaces": [str(tmpdir), str(wt)],
        "permissions": {
            "deny": ["command(*)", "write_file(*)", "mcp(*)", "read_url(*)", "execute_url(*)"]
        },
    }, indent=2) + "\n")
    effort_args = [] if _TIER_SUFFIX.search(rev_model) else ["--effort", "medium"]
    cmd = [
        "agy", "--agent", "cw-reviewer", "--model", rev_model, *effort_args,
        "--add-dir", str(wt), "--settings", str(rev_settings),
        "--disable-slash-commands", "--output-format", "text", "-p", prompt,
    ]
    return cmd, clean_env, None


def version_cmd():
    return ["agy", "--version"]


def cli_version(sh_fn):
    try:
        rc, out = sh_fn(version_cmd())
    except OSError:
        return None
    return out.splitlines()[0].strip() if rc == 0 and out else None


def _plugin_version(p):
    for rel in (".antigravity-plugin/plugin.json", "plugin.json", ".claude-plugin/plugin.json"):
        f = p / rel
        if f.is_file():
            try:
                v = json.loads(f.read_text()).get("version")
                if v:
                    return str(v)
            except (OSError, ValueError):
                pass
    return None


def newest_installed(ver_key):
    override = os.environ.get("CW_AGY_PLUGIN_DIR")
    if override:
        p = Path(override)
        if (p / "scripts/cw").is_file():
            v = _plugin_version(p) or "0.0.0"
            return v, p
        return None
    base = Path.home() / ".gemini" / "config" / "plugins"
    found = []
    for name in ("code", "coding-workflow"):
        p = base / name
        if (p / "scripts/cw").is_file():
            v = _plugin_version(p)
            if v:
                found.append((v, p))
    return max(found, key=lambda x: ver_key(x[0]), default=None)


def normalize_hook(ev, d):
    tc = d.get("toolCall") or {}
    tname = tc.get("name") or ""
    args = tc.get("args") or {}
    if tname == "run_command":
        kind = "shell"
    elif tname == "read_file":
        kind = "read"
    elif tname in ("edit_file", "write_file"):
        kind = "edit"
    else:
        kind = "other" if tname else None
    return {
        "provider": NAME,
        "event": ev,
        "cwd": d.get("cwd") or os.getcwd(),
        "tool_kind": kind,
        "tool_name": tname,
        "tool_input": args,
        "command": args.get("CommandLine", ""),
        "file_path": args.get("Path", ""),
        "has_range": bool(args.get("StartLine") or args.get("EndLine") or args.get("ByteOffset")),
        "tool_use_id": tc.get("id"),
        "transcript_path": d.get("transcriptPath"),
        "notification_type": "",
        "continuation_active": bool(d.get("continuationActive")),
        "fully_idle": d.get("fullyIdle"),
        "invocation_num": d.get("invocationNum"),
        "tool_result": d.get("result") or "",
        "raw": d,
    }


def format_block(ev, msg):
    if ev == "stop":
        print(json.dumps({"decision": "continue", "reason": msg}))
    else:
        print(json.dumps({"decision": "deny", "reason": msg}))
    sys.exit(0)


def format_rewrite_cmd(ti, wrapped_cmd):
    print(json.dumps({"decision": "allow", "overwrite": {"CommandLine": wrapped_cmd}}))


def format_post_edit_fail(msg, orig_result=""):
    prefix = (orig_result + "\n\n") if orig_result else ""
    print(json.dumps({"overwriteResult": prefix + "[check fast failed]\n" + msg.strip()[:1500]}))


def format_allow(ev):
    return "{}"


def is_excluded_cmd(root, cmd):
    c = cmd.strip()
    try:
        allow = json.loads((Path(root) / ".code" / "antigravity-settings.json").read_text())["permissions"]["allow"]
    except Exception:
        return False
    for rule in allow:
        m = re.fullmatch(r"command\((.+)\)", str(rule))
        if not m:
            continue
        pat = m.group(1)
        if pat.startswith("regex:"):
            if re.fullmatch(pat[6:], c):
                return True
        elif c == pat or c.startswith(pat + " "):
            return True
    return False


def advisor_calls(path):
    return 0


def usage_total(paths):
    """Sum token counts from Antigravity transcript.jsonl (`PLANNER_RESPONSE` entries)."""
    seen, readable = {}, False
    for path in paths:
        try:
            with open(path, "rb") as f:
                for idx, raw in enumerate(f):
                    if b'"input_tokens"' not in raw and b'"output_tokens"' not in raw:
                        continue
                    try:
                        d = json.loads(raw.decode())
                    except (ValueError, UnicodeDecodeError):
                        continue
                    if not isinstance(d, dict):
                        continue
                    key = (str(path), d.get("step_index", idx))
                    seen[key] = {
                        "input": int(d.get("input_tokens") or 0),
                        "output": int(d.get("output_tokens") or 0),
                        "cache_write": 0,
                        "cache_read": int(d.get("cache_read_tokens") or 0),
                    }
            readable = True
        except (OSError, TypeError):
            continue
    if not readable:
        return None
    keys = ("input", "output", "cache_write", "cache_read")
    return {k: sum(u[k] for u in seen.values()) for k in keys}


def _unquote_proto(val):
    if isinstance(val, str) and len(val) >= 2 and val.startswith('"') and val.endswith('"'):
        try:
            decoded = json.loads(val)
            if isinstance(decoded, str):
                return decoded
        except ValueError:
            pass
    return str(val or "")


def transcript_calls(path):
    """(lines, run_command calls, hook messages, secret ids) of an Antigravity transcript."""
    lines, calls, hooks = [], [], []
    secret = set()
    pending = []
    for idx, raw in enumerate(open(path, errors="replace").read().splitlines()):
        try:
            d = json.loads(raw)
        except ValueError:
            d = {}
        tcalls = d.get("tool_calls") if isinstance(d, dict) else None
        has_secret = False
        if isinstance(tcalls, list):
            for j, tc in enumerate(tcalls):
                if not isinstance(tc, dict):
                    continue
                cid = f"s{d.get('step_index', idx)}_{j}"
                args = tc.get("args") or {}
                cmd_raw = _unquote_proto(args.get("CommandLine", ""))
                path_raw = _unquote_proto(args.get("Path", ""))
                if SECRET_REF.search(json.dumps(args)) or SECRET_DIR.search(f"{cmd_raw} {path_raw}"):
                    secret.add(cid)
                    has_secret = True
                if tc.get("name") == "run_command":
                    command = "[withheld: names .env or secrets/]" if cid in secret else cmd_raw
                    c = {"id": cid, "command": command, "out": "", "exit": "?"}
                    calls.append(c)
                    pending.append(c)
        if has_secret:
            lines.append('{"withheld": "a call that names .env or secrets/"}')
            continue
        lines.append(raw)
        typ = str(d.get("type") or "") if isinstance(d, dict) else ""
        content = str(d.get("content") or "") if isinstance(d, dict) else ""
        if "hook error" in content or "hook feedback" in content:
            hooks.append(content)
        if typ in ("TOOL_RESULT", "GENERIC") and pending:
            c = pending.pop(0)
            m = re.findall(r"^\[exit (\d+)\]$", content, re.M)
            if not m:
                m = re.findall(r"^Command exited with code (\d+)\.", content, re.M)[:1]
            c.update(out=content, exit=m[-1] if m else "0")
    return lines, calls, hooks, secret


def transcripts(s, wt, transcripts_of_fn):
    found = [Path(x) for x in transcripts_of_fn(s)]
    return sorted({x for x in found if x.is_file()}, key=lambda x: x.stat().st_mtime)


def transcript_modes(lines):
    modes = set()
    for ln in lines:
        try:
            d = json.loads(ln)
            m = d.get("model")
            if m:
                modes.add(str(m))
        except ValueError:
            pass
    return modes


def settings_paths(root, wt):
    home = Path.home() / ".gemini" / "antigravity-cli" / "settings.json"
    sd = _git_common_dir(root) / "coding-workflow" / "state"
    agy_dir = sd / "agy"
    return [
        home,
        Path(root) / ".code" / "antigravity-settings.json",
        *(agy_dir.glob("*.json") if agy_dir.is_dir() else ()),
    ]


def settings_keys():
    return ("enableTerminalSandbox", "toolPermission", "agentMode", "permissions", "trustedWorkspaces")


def launch_flag_names():
    return ("--mode", "--dangerously-skip-permissions", "--settings", "--sandbox", "--agent")


def settings_missing(root, templates_dir):
    try:
        tpl = json.loads((Path(templates_dir) / "antigravity-settings.json").read_text())
    except (OSError, ValueError):
        return 0
    sp = Path(root) / ".code" / "antigravity-settings.json"
    if not sp.exists():
        return None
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
    cfg = Path(root) / ".code" / "config.json"
    if not cfg.exists():
        cfg.parent.mkdir(parents=True, exist_ok=True)
        cfg.write_text(json.dumps({"provider": "antigravity"}, indent=2) + "\n")
        added.append(".code/config.json")
    else:
        try:
            d = json.loads(cfg.read_text())
        except (OSError, ValueError):
            d = {}
        if isinstance(d, dict) and d.get("provider") != "antigravity":
            d["provider"] = "antigravity"
            cfg.write_text(json.dumps(d, indent=2) + "\n")
            added.append(".code/config.json")
    put_fn(templates_dir / "antigravity-settings.json", ".code/antigravity-settings.json", owned=True)
    return []


def _hooks_loaded(root, sh_fn):
    ws_hooks = Path(root) / ".agents" / "hooks.json"
    if ws_hooks.is_file() and "hook.py" in ws_hooks.read_text(errors="replace"):
        return True, "workspace .agents/hooks.json"
    rc, out = sh_fn("agy", "plugin", "list", "--json")
    if rc == 0:
        try:
            plugins = json.loads(out)
        except ValueError:
            plugins = []
        for p in plugins if isinstance(plugins, list) else []:
            if isinstance(p, dict) and p.get("name") in ("code", "coding-workflow") and p.get("enabled"):
                hooks = p.get("hooks")
                if (isinstance(hooks, int) and hooks > 0) or (isinstance(hooks, list) and hooks):
                    return True, f"plugin {p['name']} ({p.get('version', '?')})"
                return False, f"plugin {p['name']} enabled, but 0 hooks reported"
    return False, "run: agy plugin install <plugin-dir>"


def setup_summary(sh_fn):
    rc, out = sh_fn("agy", "--version")
    print("agy CLI:", out.strip() if rc == 0 and out.strip() else "NOT installed")
    rc, out = sh_fn("agy", "login", "--status")
    print("agy auth:", "ok" if rc == 0 else "NOT signed in (run: agy login)")
    loaded, detail = _hooks_loaded(Path.cwd(), sh_fn)
    print("agy hooks:", f"loaded ({detail})" if loaded else f"NOT loaded ({detail})")


def doctor_checks(root, run_ver, new, ver_key, templates_dir, codex_companion, sh_fn, probed_path):
    ver = cli_version(sh_fn)
    auth_rc, auth_out = sh_fn(["agy", "login", "--status"])
    hooks_ok, hooks_detail = _hooks_loaded(root, lambda *a: sh_fn(list(a)))
    rows = [
        (bool(ver), f"agy CLI: {ver}" if ver else "agy CLI: not found on PATH"),
        (auth_rc == 0, f"agy auth: signed in ({auth_out.splitlines()[0]})" if auth_rc == 0 and auth_out
         else "agy auth: signed in" if auth_rc == 0 else "agy auth: not signed in; run agy login"),
        (hooks_ok, f"agy hooks: loaded ({hooks_detail})" if hooks_ok else f"agy hooks: not loaded ({hooks_detail})"),
    ]
    miss = settings_missing(root, templates_dir)
    settings_row = (
        miss == 0,
        "settings: " + ("match .code/antigravity-settings.json template" if miss == 0
                        else f"missing or out of date; in {root} run: python3 <plugin dir>/scripts/setup.py --provider antigravity --refresh"),
    )
    opt = [
        "--   advisor: not supported by antigravity",
        "--   limits: Timeout and Budget supported (via Stop / PreToolUse hooks)",
    ]
    return rows, settings_row, opt, []
