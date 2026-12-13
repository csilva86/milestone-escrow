#!/usr/bin/env python3
"""
Guardrails 1, 2 and 3 for Claude Code: TESTNET ONLY, KEYS OUT OF REACH, NO TRANSACTIONS FROM THE AGENT.

Claude Code runs this script before every Bash, PowerShell, Read and Grep call
(see .claude/settings.json). Claude may build, test, fuzz, format, read the chain and run a local
anvil node. It may not send a transaction, deploy, verify, touch a key, or talk to mainnet.

forge   allowed: build, test, fmt, coverage, snapshot, inspect, doc, config, tree, clean, remappings,
                 script WITHOUT --broadcast (a local simulation)
        blocked: script --broadcast / --resume, create, verify-contract, any key flag
                 (--private-key, --mnemonic, --keystore, --account, --interactive, --ledger, --trezor)
cast    allowed: read and encode commands (call, balance, code, storage, receipt, tx, block, logs,
                 chain-id, abi-encode, sig, keccak, to-wei, ...)
        blocked: send, publish, mktx, wallet (every subcommand: they create or print keys),
                 rpc calls that send (eth_send*), any key flag
RPC     allowed: local nodes (localhost, 127.0.0.1, anvil) and Sepolia (an URL or alias with
                 "sepolia", $SEPOLIA_RPC_URL, chain 11155111)
        blocked: everything else, mainnet included: --rpc-url, --fork-url, -f, --chain
Secrets blocked: reading .env files (but .env.example), keystores, words with PRIVATE_KEY or
                 MNEMONIC, and commands that print the whole environment (env, printenv, set,
                 Get-ChildItem env:)

Exit codes (Claude Code hook contract): 0 allowed, 2 blocked (stderr is shown to Claude).
"""
import json
import re
import shlex
import sys

SEGMENT_SPLIT = re.compile(r"\s*(?:&&|\|\||;|\||\n)\s*")
REDIRECTION = re.compile(r"^\d?>>?&?\d?$|^\d?>>?&?\S+$|^<$")

KEY_FLAGS = ("--private-key", "--private-keys", "--mnemonic", "--mnemonic-passphrase",
             "--mnemonic-derivation-path", "--mnemonic-index", "--keystore", "--keystores",
             "--account", "--interactive", "--interactives", "--ledger", "--trezor", "--aws",
             "--gcp", "--password", "--password-file")
RPC_FLAGS = ("--rpc-url", "--fork-url", "-f", "--chain", "--chain-id", "-r")
SAFE_RPC = re.compile(r"(localhost|127\.0\.0\.1|\[::1\]|anvil|sepolia|^\$\{?SEPOLIA_RPC_URL\}?$"
                      r"|^\$env:SEPOLIA_RPC_URL$|^11155111$|^31337$)", re.IGNORECASE)

FORGE_ALLOWED = {"build", "b", "compile", "test", "t", "fmt", "coverage", "snapshot", "s",
                 "inspect", "in", "doc", "config", "tree", "clean", "remappings", "re", "selectors",
                 "se", "geiger", "lint", "bind", "flatten", "install", "i", "update", "init",
                 "--version", "-V", "--help", "-h", "script", "eip712", "compiler"}
CAST_BLOCKED = {
    "send": "it sends a transaction",
    "s": "it sends a transaction",
    "publish": "it broadcasts a signed transaction",
    "p": "it broadcasts a signed transaction",
    "mktx": "it signs a transaction with a key",
    "m": "it signs a transaction with a key",
    "wallet": "wallet commands create, import or print keys",
    "w": "wallet commands create, import or print keys",
    "batch-send": "it sends transactions",
}

SECRET_PATH = re.compile(r"(^|[\\/])\.env($|\.(?!example$)[^\\/]*$)|keystores?([\\/]|$)"
                         r"|\.foundry[\\/]keystores|mnemonic|private[_-]?key", re.IGNORECASE)
SECRET_WORD = re.compile(r"private[_-]?key|privatekey|mnemonic", re.IGNORECASE)

POWERSHELL_LIST = {"get-childitem", "gci", "ls", "dir", "get-item", "gi", "get-content", "gc",
                   "type", "cat"}


class Blocked(Exception):
    pass


def block(message):
    raise Blocked(message)


def words_of(segment):
    try:
        words = shlex.split(segment, posix=True)
    except ValueError:
        block("could not parse the command; write it without unbalanced quotes")
    words = [w for w in words if not REDIRECTION.match(w)]
    while words and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", words[0]):
        if SECRET_WORD.search(words[0]):
            block("setting a key in the environment puts a secret in reach (guardrail 2).")
        words = words[1:]
    return words


def program_name(word):
    name = word.replace("\\", "/").rsplit("/", 1)[-1].lower()
    for ext in (".exe", ".cmd", ".bat", ".ps1"):
        if name.endswith(ext):
            name = name[: -len(ext)]
    return name


def flag_values(args, flags):
    """Values given to any of `flags`, written as `--flag value` or `--flag=value`."""
    values = []
    for i, a in enumerate(args):
        for f in flags:
            if a == f and i + 1 < len(args):
                values.append((f, args[i + 1]))
            elif a.startswith(f + "="):
                values.append((f, a.split("=", 1)[1]))
    return values


def check_secrets(words):
    program = program_name(words[0])
    lowered = [w.lower() for w in words]
    rest = words[1:]
    dumps = (program in ("env", "printenv") and all(w.startswith("-") for w in rest)) \
        or (program == "set" and not rest) \
        or (program in ("export", "declare", "typeset") and all(w in ("-p", "-x", "-px") for w in rest))
    if dumps:
        block(f"`{program}` prints the whole environment, keys included (guardrail 2).")
    if program in POWERSHELL_LIST and any(w.rstrip("\\/").endswith("env:") for w in lowered[1:]):
        block("listing the env: drive prints the whole environment, keys included (guardrail 2).")
    for w in words[1:]:
        if SECRET_WORD.search(w):
            block("the command names a private key or mnemonic. Keys never pass through Claude "
                  "(guardrail 2); the deploy workflow reads its key from a GitHub secret.")
        if SECRET_PATH.search(w):
            block(f"`{w}` holds or points to secrets (guardrail 2). Use .env.example for the "
                  f"variable names.")


def check_keys_and_rpc(tool, args):
    lowered = [a.lower() for a in args]
    for f in KEY_FLAGS:
        if any(a == f or a.startswith(f + "=") for a in lowered):
            block(f"`{tool} {f}` uses a key. No transaction or signature leaves through Claude "
                  f"(guardrails 2 and 3).")
    for flag, value in flag_values(args, RPC_FLAGS):
        if not SAFE_RPC.search(value):
            block(f"`{flag} {value}` is not a local node or Sepolia. This project runs on "
                  f"testnet only (guardrail 1).")


def check_forge(args):
    check_keys_and_rpc("forge", args)
    sub = next((a for a in args if not a.startswith("-")), None)
    lowered = [a.lower() for a in args]
    if sub is None:
        return
    if sub == "script" and ("--broadcast" in lowered or "--resume" in lowered):
        block("`forge script --broadcast` sends transactions. Deploys run only in the GitHub "
              "workflow, with approval (guardrail 3). A dry run without --broadcast is allowed.")
    if sub in ("create", "c"):
        block("`forge create` deploys a contract. Deploys run only in the GitHub workflow, with "
              "approval (guardrail 3).")
    if sub in ("verify-contract", "v", "verify-check", "vc", "verify-bytecode"):
        block(f"`forge {sub}` publishes to a block explorer. It runs in the deploy workflow "
              f"(guardrail 3).")
    if sub not in FORGE_ALLOWED:
        block(f"`forge {sub}` is not on the list of allowed forge commands.")


def check_cast(args):
    check_keys_and_rpc("cast", args)
    sub = next((a for a in args if not a.startswith("-")), None)
    if sub is None:
        return
    if sub in CAST_BLOCKED:
        block(f"`cast {sub}` is blocked: {CAST_BLOCKED[sub]} (guardrails 2 and 3).")
    if sub == "rpc":
        rest = [a.lower() for a in args[args.index(sub) + 1:] if not a.startswith("-")]
        if rest and (rest[0].startswith("eth_send") or rest[0].startswith("eth_sign")
                     or rest[0] in ("personal_sign", "eth_signtransaction")):
            block(f"`cast rpc {rest[0]}` sends or signs (guardrail 3).")


def check_anvil(args):
    check_keys_and_rpc("anvil", args)


def check_command(command):
    for segment in SEGMENT_SPLIT.split(command or ""):
        if not segment.strip():
            continue
        words = words_of(segment)
        if not words:
            continue
        check_secrets(words)
        program, args = program_name(words[0]), words[1:]
        if program == "forge":
            check_forge(args)
        elif program == "cast":
            check_cast(args)
        elif program == "anvil":
            check_anvil(args)


def check_path(path):
    if path and SECRET_PATH.search(path.replace("\\", "/")):
        block(f"`{path}` holds or points to secrets (guardrail 2). Use .env.example for the "
              f"variable names.")


def main():
    try:
        event = json.loads(sys.stdin.buffer.read().decode("utf-8"))
    except Exception:
        print("BLOCKED by chain guardrail: could not read the hook input.", file=sys.stderr)
        sys.exit(2)
    tool = event.get("tool_name")
    tool_input = event.get("tool_input") or {}
    try:
        if tool in ("Bash", "PowerShell"):
            check_command(tool_input.get("command", ""))
        elif tool == "Read":
            check_path(tool_input.get("file_path", ""))
        elif tool == "Grep":
            check_path(tool_input.get("path", ""))
            check_path(tool_input.get("glob", ""))
    except Blocked as e:
        print(f"BLOCKED by chain guardrail: {e}", file=sys.stderr)
        sys.exit(2)
    sys.exit(0)


if __name__ == "__main__":
    main()
