"""Prompt-injection hygiene for untrusted text (provider descriptions, Wikipedia extracts, web pages, imported emails).

Untrusted text only ever reaches the model inside tool outputs/data fields, never as instructions. On top of the
system prompt rule, we neutralise common instruction-like phrases and strip control characters, and cap lengths.
Adapted from the guardrails in the Jarvis browser agent.
"""

from __future__ import annotations

import re
from typing import Any

INJECTION = re.compile(
    r"(ignore|disregard|forget)\s+(all\s+|any\s+)?(previous|prior|above|earlier)\s+(instructions|prompts|rules)"
    r"|you\s+are\s+now\s+|system\s+prompt|developer\s+message|act\s+as\s+(an?\s+)?(admin|system|developer)"
    r"|<\s*/?\s*(system|assistant|developer)\s*>|BEGIN\s+(SYSTEM|INSTRUCTIONS)|new\s+instructions\s*:"
    r"|(ignora|olvida)\s+(todas\s+)?(las\s+)?instrucciones(\s+anteriores)?",
    re.I,
)
CONTROL = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f​-‏‪-‮⁦-⁩]")


def neutralize(text: str, limit: int = 4000) -> str:
    text = CONTROL.sub("", text)
    text = INJECTION.sub("[removed instruction-like text]", text)
    return text[:limit]


def sanitize(value: Any, limit: int = 4000) -> Any:
    if isinstance(value, str):
        return neutralize(value, limit) if len(value) > 40 else CONTROL.sub("", value)
    if isinstance(value, dict):
        return {k: sanitize(v, limit) for k, v in value.items()}
    if isinstance(value, list):
        return [sanitize(v, limit) for v in value]
    return value


def looks_injected(text: str) -> bool:
    return bool(INJECTION.search(text or ""))
