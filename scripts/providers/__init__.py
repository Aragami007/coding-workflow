"""Provider registry for coding-workflow. Standard library only."""
import json
from pathlib import Path

from . import antigravity, claude

_PROVIDERS = {
    "claude": claude,
    "antigravity": antigravity,
}
VALID_PROVIDERS = tuple(_PROVIDERS)


def repo_provider(root):
    """Configured provider name for `root` (defaults to 'claude')."""
    try:
        cfg = json.loads((Path(root) / ".code" / "config.json").read_text())
        if isinstance(cfg, dict) and cfg.get("provider"):
            return str(cfg["provider"])
    except (OSError, ValueError):
        pass
    return "claude"


def get(name="claude"):
    """Return provider module for `name`, or raise ValueError."""
    if name not in _PROVIDERS:
        raise ValueError(f"unknown provider {name!r}; expected one of {', '.join(VALID_PROVIDERS)}")
    return _PROVIDERS[name]


def for_repo(root):
    """Return provider module configured for `root`."""
    return get(repo_provider(root))


def detect_hook_provider(payload):
    """Infer which provider emitted hook stdin JSON `payload`."""
    if any(k in payload for k in (
        "hookEventName", "toolCall", "conversationId", "rootConversationId",
        "transcriptPath", "continuationActive", "invocationNum", "fullyIdle",
    )):
        return "antigravity"
    return "claude"
