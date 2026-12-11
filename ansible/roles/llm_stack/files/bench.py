#!/usr/bin/env python3
"""Run the same prompts against one local LLM backend and write a Markdown report.

  llm-bench qwen                      # Ollama  on 127.0.0.1:11434
  llm-bench inkling                   # llama.cpp on 127.0.0.1:8080
  llm-bench inkling --max-tokens 1500 --only math,code
  llm-bench --baseline                # just print current GPU / RAM usage (run it with the stack off)

Standard library only. Needs the backend running (llm-switch <name> --now).
The report lands in ./results/<backend>-<date>.md; open two of them side by side to compare.
"""
import argparse
import datetime
import json
import os
import subprocess
import sys
import threading
import time
import urllib.request

BACKENDS = {
    "qwen": {"url": "http://127.0.0.1:11434/v1", "model": "qwen3:8b"},
    "inkling": {"url": "http://127.0.0.1:8080/v1", "model": "inkling"},
}


def n_lines(n):
    return lambda a: len([l for l in a.strip().splitlines() if l.strip()]) == n


def has_amounts(a):
    def has(*options):
        return any(o in a for o in options)
    return has("19.2", "19,2") and has("38.4", "38,4") and has("29.4", "29,4")


# (id, prompt, automatic check on the final answer or None). Checks are crude: read the answers too.
PROMPTS = [
    ("math",
     "Three friends share a restaurant bill of 87 euros. Alice pays twice what Bob pays, and Carol "
     "pays 9 euros less than Alice. How much does each person pay? End with one line giving the "
     "three amounts.",
     has_amounts),
    ("strawberry",
     "How many times does the letter r appear in the word strawberry? Answer with just the number.",
     lambda a: a.strip().strip(".!").lower() in ("3", "three")),
    ("code",
     "Write a Python function that returns the n-th Fibonacci number iteratively, then state its "
     "time complexity in one sentence.",
     lambda a: "def " in a and "o(n)" in a.lower().replace(" ", "")),
    ("format",
     "List exactly five fruits, one per line, with no other text.",
     n_lines(5)),
    ("french",
     "Explique en trois phrases, pour un enfant de 10 ans, pourquoi le ciel est bleu.",
     None),
    ("explain",
     "Explain the difference between TCP and UDP in about 120 words.",
     None),
]


def gpu_used_mib():
    try:
        out = subprocess.run(
            ["nvidia-smi", "--query-gpu=memory.used", "--format=csv,noheader,nounits"],
            capture_output=True, text=True, timeout=5, check=True).stdout
        return int(out.strip().splitlines()[0])
    except (OSError, subprocess.SubprocessError, ValueError, IndexError):
        return None


def ram_used_mib():
    """MemTotal - MemAvailable. mmap'ed model weights count as reclaimable page cache, so this
    understates what llama.cpp really uses: cross-check with `free -h` or `sudo podman stats`."""
    try:
        info = {}
        with open("/proc/meminfo") as f:
            for line in f:
                key, val = line.split(":", 1)
                info[key] = int(val.split()[0])
        return (info["MemTotal"] - info["MemAvailable"]) // 1024
    except (OSError, KeyError, ValueError):
        return None


class Sampler(threading.Thread):
    """Records peak GPU memory and peak system RAM while a request runs."""

    def __init__(self, every=0.5):
        super().__init__(daemon=True)
        self.every = every
        self.stop_evt = threading.Event()
        self.gpu_peak = None
        self.ram_peak = None

    def run(self):
        while not self.stop_evt.is_set():
            g, r = gpu_used_mib(), ram_used_mib()
            if g is not None:
                self.gpu_peak = max(self.gpu_peak or 0, g)
            if r is not None:
                self.ram_peak = max(self.ram_peak or 0, r)
            self.stop_evt.wait(self.every)

    def finish(self):
        self.stop_evt.set()
        self.join(timeout=5)
        return self.gpu_peak, self.ram_peak


def stream_chat(base_url, model, prompt, args):
    body = {
        "model": model,
        "messages": [{"role": "user", "content": prompt}],
        "stream": True,
        "stream_options": {"include_usage": True},
        "max_tokens": args.max_tokens,
        "temperature": args.temperature,
        "top_p": args.top_p,
        "seed": args.seed,
    }
    if args.effort:
        body["reasoning_effort"] = args.effort      # best effort: ignored if the backend does not know it
    req = urllib.request.Request(
        base_url.rstrip("/") + "/chat/completions",
        data=json.dumps(body).encode(),
        headers={"Content-Type": "application/json", "Authorization": "Bearer none"})

    t0 = time.perf_counter()
    first = None
    chunks = 0
    usage = None
    answer, reasoning = [], []
    with urllib.request.urlopen(req, timeout=args.timeout) as resp:
        for raw in resp:
            line = raw.decode("utf-8", "replace").strip()
            if not line.startswith("data:"):
                continue
            data = line[5:].strip()
            if data == "[DONE]":
                break
            try:
                obj = json.loads(data)
            except ValueError:
                continue
            if obj.get("usage"):
                usage = obj["usage"]
            for choice in obj.get("choices") or []:
                delta = choice.get("delta") or {}
                think = delta.get("reasoning_content") or delta.get("reasoning")
                text = delta.get("content")
                if think or text:
                    if first is None:
                        first = time.perf_counter()
                    chunks += 1
                if think:
                    reasoning.append(think)
                if text:
                    answer.append(text)
    t1 = time.perf_counter()

    tokens = usage.get("completion_tokens") if usage else None
    approx = tokens is None
    if approx:
        tokens = chunks                              # one chunk is roughly one token
    gen_s = (t1 - first) if first else 0.0
    return {
        "ttft": (first - t0) if first else None,
        "total": t1 - t0,
        "tokens": tokens,
        "tokens_approx": approx,
        "tok_s": (tokens / gen_s) if gen_s > 0 and tokens else None,
        "answer": "".join(answer),
        "reasoning": "".join(reasoning),
    }


def fmt(v, nd=1, suffix=""):
    return "n/a" if v is None else f"{v:.{nd}f}{suffix}"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("backend", nargs="?", choices=sorted(BACKENDS))
    ap.add_argument("--baseline", action="store_true", help="print current GPU/RAM usage and exit")
    ap.add_argument("--url", help="override the OpenAI-compatible base URL")
    ap.add_argument("--model", help="override the model name sent to the server")
    ap.add_argument("--only", help="comma-separated prompt ids to run")
    ap.add_argument("--max-tokens", type=int, default=2048, help="includes thinking tokens (default 2048)")
    ap.add_argument("--temperature", type=float, default=0.6)
    ap.add_argument("--top-p", type=float, default=0.95)
    ap.add_argument("--seed", type=int, default=42)
    ap.add_argument("--effort", help="reasoning_effort to send (best effort, backend dependent)")
    ap.add_argument("--timeout", type=int, default=900)
    ap.add_argument("--out", default="results")
    args = ap.parse_args()

    if args.baseline:
        print(f"GPU used: {fmt(gpu_used_mib(), 0, ' MiB')} | RAM used: {fmt(ram_used_mib(), 0, ' MiB')}")
        return
    if not args.backend:
        ap.error("give a backend (qwen or inkling) or --baseline")

    cfg = BACKENDS[args.backend]
    base_url = args.url or cfg["url"]
    model = args.model or cfg["model"]
    wanted = set(args.only.split(",")) if args.only else None
    prompts = [p for p in PROMPTS if not wanted or p[0] in wanted]
    if not prompts:
        ap.error("--only matched no prompt id")

    print(f"Backend {args.backend} | {model} | {base_url}")
    print(f"Before warm-up: GPU {fmt(gpu_used_mib(), 0, ' MiB')} | RAM {fmt(ram_used_mib(), 0, ' MiB')}")

    # Warm-up: Ollama loads the model on the first request, so time it separately.
    warm_args = argparse.Namespace(**{**vars(args), "max_tokens": 8})
    t = time.perf_counter()
    try:
        stream_chat(base_url, model, "Say hi.", warm_args)
    except OSError as e:
        sys.exit(f"Cannot reach {base_url}: {e}\nIs the backend running? Try: llm-switch {args.backend} --now")
    cold = time.perf_counter() - t
    print(f"Cold start / first request: {cold:.1f} s")

    rows = []
    for pid, prompt, check in prompts:
        print(f"- {pid} ...", end=" ", flush=True)
        sampler = Sampler()
        sampler.start()
        try:
            r = stream_chat(base_url, model, prompt, args)
        finally:
            gpu_peak, ram_peak = sampler.finish()
        r.update(id=pid, prompt=prompt, gpu_peak=gpu_peak, ram_peak=ram_peak)
        if not r["answer"].strip():
            r["check"] = "EMPTY (out of tokens while thinking?)"
        elif check is None:
            r["check"] = "-"
        else:
            r["check"] = "pass" if check(r["answer"]) else "FAIL"
        rows.append(r)
        print(f"{fmt(r['tok_s'])} tok/s, {r['total']:.0f} s, check: {r['check']}")

    os.makedirs(args.out, exist_ok=True)
    stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M")
    path = os.path.join(args.out, f"{args.backend}-{stamp}.md")
    with open(path, "w") as f:
        f.write(f"# {args.backend} ({model})\n\n")
        f.write(f"- date: {datetime.datetime.now().isoformat(timespec='seconds')}\n")
        f.write(f"- endpoint: {base_url}\n")
        f.write(f"- sampling: temperature {args.temperature}, top_p {args.top_p}, seed {args.seed}, "
                f"max_tokens {args.max_tokens}, effort {args.effort or 'backend default'}\n")
        f.write(f"- cold start / first request: {cold:.1f} s\n\n")
        f.write("| prompt | time to 1st token (s) | tokens | tok/s | total (s) | GPU peak (MiB) "
                "| RAM used peak (MiB) | check |\n|---|---|---|---|---|---|---|---|\n")
        for r in rows:
            tok = f"{r['tokens']}{'~' if r['tokens_approx'] else ''}"
            f.write(f"| {r['id']} | {fmt(r['ttft'])} | {tok} | {fmt(r['tok_s'])} | {r['total']:.0f} "
                    f"| {fmt(r['gpu_peak'], 0)} | {fmt(r['ram_peak'], 0)} | {r['check']} |\n")
        f.write("\ntok/s = completion tokens (thinking included) / time since first token. "
                "`~` means the server sent no usage data and chunks were counted instead.\n")
        f.write("RAM figure is MemTotal - MemAvailable: memory-mapped weights are page cache and "
                "are under-counted, check `free -h` / `sudo podman stats` as well.\n\n")
        for r in rows:
            f.write(f"## {r['id']}\n\n**Prompt:** {r['prompt']}\n\n")
            f.write(f"**Answer** (check: {r['check']}):\n\n{r['answer'].strip() or '_empty_'}\n\n")
            if r["reasoning"].strip():
                f.write(f"<details><summary>Thinking ({len(r['reasoning'])} characters)</summary>\n\n"
                        f"{r['reasoning'].strip()}\n\n</details>\n\n")
    print(f"\nReport written to {path}")


if __name__ == "__main__":
    main()
