"""
The README's "Guardrails in action" shows real hook answers. This test replays every command in
that block and checks the hook still answers exactly as shown, so the README cannot drift from
the code.
"""
import json
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
HOOK = ROOT / ".claude" / "hooks" / "guard_chain.py"


def examples():
    readme = (ROOT / "README.md").read_text(encoding="utf-8")
    section = readme.split("## Guardrails in action", 1)[1]
    block = re.search(r"```console\n(.*?)```", section, re.S).group(1)
    pairs = []
    for chunk in block.strip().split("\n\n"):
        command, answer = chunk.split("\n", 1)
        assert command.startswith("$ ")
        pairs.append((command[2:], answer.strip()))
    return pairs


def hook(command):
    event = {"tool_name": "Bash", "tool_input": {"command": command}}
    result = subprocess.run([sys.executable, str(HOOK)], capture_output=True,
                            input=json.dumps(event).encode("utf-8"))
    return result.returncode, result.stderr.decode("utf-8", errors="replace").strip()


def test_the_readme_shows_blocked_and_allowed_examples():
    answers = [answer for _, answer in examples()]
    assert sum(a.startswith("BLOCKED") for a in answers) >= 4
    assert "(allowed)" in answers


def test_every_example_matches_the_hook():
    for command, shown in examples():
        code, stderr = hook(command)
        if shown == "(allowed)":
            assert code == 0, f"{command}: README says allowed, hook blocks: {stderr}"
        else:
            assert code == 2, f"{command}: README says blocked, hook allows"
            assert stderr == shown, f"{command}: the hook now answers:\n{stderr}"
