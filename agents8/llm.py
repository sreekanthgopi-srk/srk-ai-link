"""Optional LLM client (Claude / OpenAI) with a hard latency budget. Keys only from environment variables."""
from __future__ import annotations
import json
import os
import time
from typing import Optional, Tuple

import config as C


def ask_json(system: str, user: str) -> Tuple[Optional[dict], int, str]:
    """Returns (json dict or None, latency ms, error text)."""
    t0 = time.time()
    try:
        import requests
        if C.LLM_PROVIDER.upper() == "ANTHROPIC":
            key = os.environ.get("ANTHROPIC_API_KEY", "")
            if not key:
                return None, 0, "ANTHROPIC_API_KEY not set"
            r = requests.post("https://api.anthropic.com/v1/messages", timeout=C.LLM_TIMEOUT_SEC,
                              headers={"x-api-key": key, "anthropic-version": "2023-06-01", "content-type": "application/json"},
                              json={"model": C.LLM_MODEL_ANTHROPIC, "max_tokens": 300, "system": system,
                                    "messages": [{"role": "user", "content": user}]})
            r.raise_for_status()
            text = "".join(b.get("text", "") for b in r.json().get("content", []))
        else:
            key = os.environ.get("OPENAI_API_KEY", "")
            if not key:
                return None, 0, "OPENAI_API_KEY not set"
            r = requests.post("https://api.openai.com/v1/chat/completions", timeout=C.LLM_TIMEOUT_SEC,
                              headers={"Authorization": f"Bearer {key}"},
                              json={"model": C.LLM_MODEL_OPENAI, "response_format": {"type": "json_object"}, "max_tokens": 300,
                                    "messages": [{"role": "system", "content": system}, {"role": "user", "content": user}]})
            r.raise_for_status()
            text = r.json()["choices"][0]["message"]["content"]
        ms = int((time.time() - t0) * 1000)
        if ms > C.LLM_TIMEOUT_SEC * 1000:
            return None, ms, "too slow"
        s, e = text.find("{"), text.rfind("}")
        return json.loads(text[s:e + 1]), ms, ""
    except Exception as ex:
        return None, int((time.time() - t0) * 1000), f"{type(ex).__name__}: {ex}"[:120]
