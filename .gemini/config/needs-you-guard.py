#!/usr/bin/env python3
"""Antigravity Stop hook: programmatically enforce Firstmate Needs You deck sync.

When Firstmate finishes a turn with a question/decision/approval ask for the
captain without having updated state/.deck-needs.json, this hook bounces the
turn back once via {"decision":"continue","reason":...} so Firstmate writes the
Needs You card immediately.

Fast-path (0 ms, 0 API calls):
  - Non-Firstmate workspace, non-NO_TOOL_CALL termination, or already bounced
    for this turn -> allow stop ({}).
  - No '?' outside URLs/code in last assistant message -> allow stop ({}).
  - state/.deck-needs.json is non-empty and modified within last 90s -> allow ({}).

Slow-path (~200 ms via OpenRouter typesafe/jev-1.13):
  - Binary classification: YES (asks user for decision/approval/choice/action)
    vs NO (rhetorical, informational, already handled).
  - Always fails open ({}) on any network/parse error.
"""

import json
import os
import re
import sys
import time
import urllib.request


def allow() -> None:
    print("{}")
    sys.exit(0)


def bounce(reason: str) -> None:
    print(json.dumps({"decision": "continue", "reason": reason}))
    sys.exit(0)


def load_env(path: str) -> dict:
    env = {}
    try:
        with open(path, "r", encoding="utf-8") as f:
            for line in f:
                s = line.strip()
                if not s or s.startswith("#") or "=" not in s:
                    continue
                k, v = s.split("=", 1)
                env[k.strip()] = v.strip().strip('"').strip("'")
    except OSError:
        pass
    return env


def last_assistant_reply(transcript_path: str):
    if not transcript_path or not os.path.isfile(transcript_path):
        return None, None
    last_step = None
    last_text = None
    try:
        with open(transcript_path, "r", encoding="utf-8") as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue
                try:
                    row = json.loads(line)
                except json.JSONDecodeError:
                    continue
                if row.get("type") == "PLANNER_RESPONSE" and not row.get("tool_calls"):
                    content = row.get("content")
                    if isinstance(content, str) and content.strip():
                        last_step = row.get("step_index")
                        last_text = content.strip()
    except OSError:
        return None, None
    return last_step, last_text


def has_question_signal(text: str) -> bool:
    cleaned = re.sub(r"https?://\S+", "", text)
    cleaned = re.sub(r"```.*?```", "", cleaned, flags=re.S)
    cleaned = re.sub(r"`[^`]*`", "", cleaned)
    return "?" in cleaned


def deck_needs_fresh_and_nonempty(needs_path: str, max_age_sec: float = 90.0) -> bool:
    try:
        st = os.stat(needs_path)
        if time.time() - st.st_mtime > max_age_sec:
            return False
        with open(needs_path, "r", encoding="utf-8") as f:
            data = json.load(f)
        return isinstance(data, list) and len(data) > 0
    except Exception:
        return False


def classify_with_jev(text: str, api_key: str, model: str) -> bool:
    payload = {
        "model": model,
        "state": {"assistant_message": text[:2500]},
        "questions": {
            "needs_you": {
                "type": "choice",
                "instructions": (
                    "Read `assistant_message`. Choose `needs_user_action` if the assistant is asking "
                    "the user to make a decision, give approval, choose among options, visually verify "
                    "a UI/PR, confirm a draft, or perform a physical action. Choose `no_action_needed` "
                    "if the message is purely a status update, confirmation, rhetorical remark, or "
                    "already resolved."
                ),
                "criteria": {
                    "needs_user_action": (
                        "The assistant is asking the user for a decision, approval, choice, visual "
                        "verification, confirmation, or physical action."
                    ),
                    "no_action_needed": (
                        "The message is only informational, a status update, a confirmation, or "
                        "does not require the user to choose or approve anything."
                    ),
                },
            }
        },
    }
    req = urllib.request.Request(
        "https://openrouter.ai/api/alpha/decisions",
        data=json.dumps(payload).encode("utf-8"),
        headers={
            "Content-Type": "application/json",
            "Authorization": f"Bearer {api_key}",
        },
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=6) as resp:
        body = json.loads(resp.read().decode("utf-8"))
    answers = body.get("answers") or body.get("decisions") or body
    q = answers.get("needs_you") if isinstance(answers, dict) else None
    if isinstance(q, dict):
        val = q.get("value") or q.get("choice") or ""
        return str(val) == "needs_user_action"
    return str(q) == "needs_user_action"


def main() -> None:
    try:
        raw = sys.stdin.read()
        if not raw.strip():
            allow()
        payload = json.loads(raw)
    except Exception:
        allow()

    term_reason = payload.get("terminationReason") or ""
    if term_reason and term_reason != "NO_TOOL_CALL":
        allow()

    if payload.get("continuationActive"):
        allow()

    cwd = payload.get("cwd") or ""
    if not cwd or not os.path.isdir(os.path.join(cwd, "state")) or not os.path.isfile(os.path.join(cwd, "bin", "fm-session-start.sh")):
        allow()

    state_dir = os.path.join(cwd, "state")
    needs_path = os.path.join(state_dir, ".deck-needs.json")
    guard_stamp = os.path.join(state_dir, ".needs-you-guard-last")

    # Never bounce if away mode is active.
    if os.path.exists(os.path.join(state_dir, ".afk")):
        allow()

    conv_id = str(payload.get("conversationId") or "")
    transcript_path = payload.get("transcriptPath") or ""
    step_idx, text = last_assistant_reply(transcript_path)
    if not text:
        allow()

    # Fast deterministic pre-filter.
    if not has_question_signal(text):
        allow()

    # Already synced to Needs You during this turn?
    if deck_needs_fresh_and_nonempty(needs_path):
        allow()

    # Never bounce the same conversation+step twice.
    token = f"{conv_id}:{step_idx}"
    try:
        if os.path.isfile(guard_stamp):
            with open(guard_stamp, "r", encoding="utf-8") as f:
                if f.read().strip() == token:
                    allow()
    except OSError:
        pass

    env = load_env(os.path.join(cwd, ".env"))
    api_key = os.environ.get("OPENROUTER_API_KEY") or env.get("OPENROUTER_API_KEY") or ""
    if not api_key:
        allow()
    model = os.environ.get("FM_DISPATCH_MODEL") or env.get("FM_DISPATCH_MODEL") or "typesafe/jev-1.13"

    try:
        needs_card = classify_with_jev(text, api_key, model)
    except Exception:
        allow()

    if not needs_card:
        allow()

    try:
        with open(guard_stamp, "w", encoding="utf-8") as f:
            f.write(token + "\n")
    except OSError:
        pass

    bounce(
        "[needs-you-guard] Your last message asked the captain a question/decision without updating "
        "state/.deck-needs.json. Write the matching entry (id, kind, summary, plain-string options, "
        "plus url/images if applicable) to state/.deck-needs.json now, then send a one-line confirmation."
    )


if __name__ == "__main__":
    main()
