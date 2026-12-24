"""Real OpenAI check: one Responses API call with a strict function tool, then a strict JSON final answer.

Usage:  TRIPLUNE_OPENAI_API_KEY=sk-... uv run python scripts/verify_openai.py
Prints the tool call the model made, the final structured answer and the cost. Exits non-zero on failure.
"""

from __future__ import annotations

import asyncio
import json
import sys

from app.agents.components import ANSWER_SCHEMA
from app.agents.llm import LLMError, OpenAIResponses, ToolSpec
from app.agents.schema import obj, string
from app.config import get_settings


async def main() -> int:
    key = get_settings().openai_api_key
    if key is None:
        print("Set TRIPLUNE_OPENAI_API_KEY first.")
        return 2
    llm = OpenAIResponses(key.get_secret_value())
    tool = ToolSpec("get_weather", "Weather for a city", obj({"place": string()}))
    instructions = "You are a travel assistant. Use tools for facts. Answer in English."
    items: list[dict] = [{"role": "user", "content": "Is it going to rain in Lisbon tomorrow?"}]
    try:
        first = await llm.respond(instructions=instructions, input_items=items, tools=[tool], response_schema=ANSWER_SCHEMA)
        print("model:", first.model, "tool calls:", [(c.name, c.arguments) for c in first.tool_calls])
        if not first.tool_calls:
            print("The model answered without calling the tool:", first.text)
            return 1
        items += first.output_items
        for call in first.tool_calls:
            items.append({"type": "function_call_output", "call_id": call.call_id,
                          "output": json.dumps({"ref": "weather:1", "days": [{"date": "tomorrow", "rain_prob": 70}]})})
        final = await llm.respond(instructions=instructions, input_items=items, tools=[tool], response_schema=ANSWER_SCHEMA)
        print("answer:", json.dumps(final.parsed(), indent=2, ensure_ascii=False))
        print(f"cost: ${first.usage.cost_usd + final.usage.cost_usd:.5f}")
        return 0
    except LLMError as exc:
        print("OpenAI call failed:", exc)
        return 1


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))
