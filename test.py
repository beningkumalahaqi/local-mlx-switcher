#!/usr/bin/env python3
"""Local MLX inference smoke test for Gemma 4 E2B (4-bit) on Apple Silicon.

Loads the model strictly from ./models/gemma-4-e2b-it-4bit, so it proves the
local copy is used rather than a fresh Hub download.
"""

import os
import resource
import time
from pathlib import Path

import mlx.core as mx
from mlx_lm import load, stream_generate

MODEL_DIR = Path(__file__).parent / "models" / "gemma-4-e2b-it-4bit"
PROMPT = (
    "Explain what machine learning is in simple terms and give three practical examples."
)
MAX_TOKENS = 200


def main() -> int:
    if not MODEL_DIR.is_dir():
        raise SystemExit(f"Model directory missing: {MODEL_DIR}")
    weights = MODEL_DIR / "model.safetensors"
    if not weights.is_file():
        raise SystemExit(f"Model weights missing: {weights}")

    print(f"Model dir      : {MODEL_DIR}")
    print(f"Weights size   : {weights.stat().st_size / 1e9:.2f} GB")
    print(f"MLX version    : {mx.__version__}")
    print(f"Default device : {mx.default_device()}")
    print(f"Metal available: {mx.metal.is_available()}")
    if str(mx.default_device()).startswith("Device(gpu"):
        print("Acceleration   : Metal GPU active")

    t0 = time.perf_counter()
    model, tokenizer = load(str(MODEL_DIR))
    load_s = time.perf_counter() - t0
    print(f"Model load     : {load_s:.1f}s")

    # stream_generate does not apply the chat template; Gemma 4 answers in the
    # wrong format (and stops immediately) on a raw prompt, so format it here.
    messages = [{"role": "user", "content": PROMPT}]
    try:
        prompt = tokenizer.apply_chat_template(
            messages, add_generation_prompt=True, enable_thinking=False
        )
    except TypeError:
        prompt = tokenizer.apply_chat_template(messages, add_generation_prompt=True)

    print(f"\nPrompt: {PROMPT}\n\n--- response ---")
    t0 = time.perf_counter()
    first = None
    text = []
    n_tokens = 0
    for response in stream_generate(model, tokenizer, prompt, max_tokens=MAX_TOKENS):
        if first is None:
            first = time.perf_counter() - t0
        text.append(response.text)
        n_tokens += 1
        print(response.text, end="", flush=True)
    total = time.perf_counter() - t0
    print("\n--- end ---\n")

    answer = "".join(text).strip()
    tps = n_tokens / total if total > 0 else 0.0
    peak_gb = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / 1e9

    print(f"Tokens generated : {n_tokens}")
    print(f"Time to first    : {first:.2f}s" if first else "Time to first    : n/a")
    print(f"Total time       : {total:.2f}s")
    print(f"Speed            : {tps:.2f} tokens/sec")
    print(f"Peak RSS         : {peak_gb:.2f} GB")
    print(f"Peak MLX memory  : {mx.get_peak_memory() / 1e9:.2f} GB")
    print(f"Non-empty answer : {bool(answer)} ({len(answer)} chars)")

    ok = n_tokens > 0 and len(answer) > 40
    print("\nRESULT:", "PASS" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
