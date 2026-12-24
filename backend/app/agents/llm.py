"""Provider-agnostic LLM interface used by the orchestrator.

Only the orchestrator talks to an LLM; tools and providers never do. Swapping OpenAI for another vendor means adding
one class here. The OpenAI implementation targets the Responses API with strict function tools and strict JSON-schema
final answers, ``store: false`` (we keep history ourselves), and records token usage for cost control.
"""

from __future__ import annotations

import json
from collections.abc import Sequence
from dataclasses import dataclass, field
from typing import Any, Literal, Protocol

import httpx

from app.config import get_settings

# USD per 1M tokens (input, cached input, output). Kept in config-like table; update when pricing changes.
PRICES: dict[str, tuple[float, float, float]] = {
    "gpt-6-luna": (0.10, 0.01, 0.50),
    "gpt-6.2-sol": (2.0, 0.10, 10.0),
    "gpt-6.2-astra": (8.0, 0.40, 40.0),
    "gpt-6.1-terra": (1.0, 0.05, 5.0),
}


class LLMUnavailable(RuntimeError):
    """No AI provider configured for this user — callers fall back to the rule-based planner."""


class LLMError(RuntimeError):
    def __init__(self, message: str, *, retryable: bool = False, code: str | None = None):
        super().__init__(message)
        self.retryable = retryable
        self.code = code


@dataclass
class ToolSpec:
    name: str
    description: str
    parameters: dict[str, Any]


@dataclass
class ToolCall:
    call_id: str
    name: str
    arguments: dict[str, Any]


@dataclass
class Usage:
    input_tokens: int = 0
    cached_tokens: int = 0
    output_tokens: int = 0
    cost_usd: float = 0.0

    def add(self, other: Usage) -> None:
        self.input_tokens += other.input_tokens
        self.cached_tokens += other.cached_tokens
        self.output_tokens += other.output_tokens
        self.cost_usd += other.cost_usd


@dataclass
class LLMResult:
    text: str | None
    tool_calls: list[ToolCall]
    output_items: list[dict[str, Any]]  # raw items to append to the next request's input
    usage: Usage = field(default_factory=Usage)
    model: str = ""
    refusal: str | None = None

    def parsed(self) -> dict[str, Any] | None:
        if not self.text:
            return None
        try:
            value = json.loads(self.text)
        except json.JSONDecodeError:
            return None
        return value if isinstance(value, dict) else None


class LLMProvider(Protocol):
    name: str

    async def respond(
        self,
        *,
        instructions: str,
        input_items: Sequence[dict[str, Any]],
        tools: Sequence[ToolSpec] = (),
        response_schema: dict[str, Any] | None = None,
        tier: Literal["fast", "smart"] = "fast",
        reasoning_effort: str | None = None,
    ) -> LLMResult: ...


def cost_of(model: str, usage: Usage) -> float:
    price = PRICES.get(model)
    if not price:
        return 0.0
    fresh_input = max(0, usage.input_tokens - usage.cached_tokens)
    return (fresh_input * price[0] + usage.cached_tokens * price[1] + usage.output_tokens * price[2]) / 1_000_000


class OpenAIResponses:
    """OpenAI Responses API over HTTPS. Works with an app-managed key or a user's own key (BYOK)."""

    name = "openai"

    def __init__(self, api_key: str, *, base_url: str | None = None, client: httpx.AsyncClient | None = None):
        if not api_key:
            raise LLMUnavailable("Missing OpenAI API key")
        settings = get_settings()
        self._key = api_key
        self._base = (base_url or settings.openai_base_url).rstrip("/")
        self._client = client
        self._models = {"fast": settings.openai_model_fast, "smart": settings.openai_model_smart}

    async def _post(self, body: dict[str, Any]) -> dict[str, Any]:
        client = self._client or httpx.AsyncClient(timeout=httpx.Timeout(120.0, connect=10.0))
        try:
            resp = await client.post(
                f"{self._base}/responses",
                json=body,
                headers={"Authorization": f"Bearer {self._key}", "Content-Type": "application/json"},
            )
        except httpx.HTTPError as exc:
            raise LLMError(f"OpenAI request failed: {exc}", retryable=True) from exc
        finally:
            if self._client is None:
                await client.aclose()
        if resp.status_code >= 400:
            try:
                err = resp.json().get("error") or resp.json()
            except ValueError:
                err = {"message": resp.text[:200]}
            message = err.get("message") if isinstance(err, dict) else str(err)
            code = err.get("code") if isinstance(err, dict) else None
            raise LLMError(
                f"OpenAI error {resp.status_code}: {message}",
                retryable=resp.status_code in (408, 409, 429, 500, 502, 503, 504),
                code=code,
            )
        return resp.json()

    async def respond(
        self,
        *,
        instructions: str,
        input_items: Sequence[dict[str, Any]],
        tools: Sequence[ToolSpec] = (),
        response_schema: dict[str, Any] | None = None,
        tier: Literal["fast", "smart"] = "fast",
        reasoning_effort: str | None = None,
    ) -> LLMResult:
        model = self._models[tier]
        body: dict[str, Any] = {
            "model": model,
            # Reusable rules go first as a developer message so prompt caching applies across turns.
            "input": [{"role": "developer", "content": instructions}, *input_items],
            "store": False,
        }
        if tools:
            body["tools"] = [
                {"type": "function", "name": t.name, "description": t.description, "parameters": t.parameters,
                 "strict": True}
                for t in tools
            ]
            body["tool_choice"] = "auto"
            body["parallel_tool_calls"] = True
        if response_schema:
            body["text"] = {"format": {"type": "json_schema", "name": "assistant_answer", "strict": True,
                                       "schema": response_schema}}
        if reasoning_effort:
            body["reasoning"] = {"effort": reasoning_effort}
        data = await self._post(body)
        return parse_response(data, model)


def parse_response(data: dict[str, Any], model: str) -> LLMResult:
    text_parts: list[str] = []
    calls: list[ToolCall] = []
    refusal = None
    output = data.get("output") or []
    for item in output:
        if item.get("type") == "function_call":
            try:
                args = json.loads(item.get("arguments") or "{}")
            except json.JSONDecodeError:
                args = {"__invalid_json__": item.get("arguments")}
            calls.append(ToolCall(call_id=item["call_id"], name=item["name"], arguments=args))
        elif item.get("type") == "message":
            for part in item.get("content", []):
                if part.get("type") == "output_text":
                    text_parts.append(part.get("text", ""))
                elif part.get("type") == "refusal":
                    refusal = part.get("refusal")
    raw_usage = data.get("usage") or {}
    usage = Usage(
        input_tokens=raw_usage.get("input_tokens", 0),
        cached_tokens=(raw_usage.get("input_tokens_details") or {}).get("cached_tokens", 0),
        output_tokens=raw_usage.get("output_tokens", 0),
    )
    usage.cost_usd = cost_of(model, usage)
    if data.get("status") == "incomplete" and not calls and not text_parts:
        reason = (data.get("incomplete_details") or {}).get("reason", "unknown")
        raise LLMError(f"Model response incomplete ({reason})", retryable=False)
    return LLMResult(
        text="".join(text_parts) or None, tool_calls=calls, output_items=output, usage=usage, model=model,
        refusal=refusal,
    )


class ScriptedLLM:
    """Deterministic provider for tests and demos: replays a list of canned results, optionally via a callback."""

    name = "scripted"

    def __init__(self, script: list[LLMResult] | None = None, handler: Any = None):
        self.script = list(script or [])
        self.handler = handler
        self.calls: list[dict[str, Any]] = []

    async def respond(self, **kwargs: Any) -> LLMResult:
        self.calls.append(kwargs)
        if self.handler is not None:
            return await self.handler(**kwargs)
        if not self.script:
            raise LLMError("Script exhausted")
        return self.script.pop(0)
