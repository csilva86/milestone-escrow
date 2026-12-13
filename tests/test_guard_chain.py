"""
Tests for .claude/hooks/guard_chain.py (guardrails 1, 2 and 3): Claude may build, test, fuzz and
read the chain, but it cannot send a transaction, deploy, touch a key or talk to mainnet.
Each test runs the hook exactly as Claude Code does: JSON on stdin, exit code 0 or 2.
"""
import json
import pathlib
import subprocess
import sys

import pytest

HOOK = pathlib.Path(__file__).resolve().parents[1] / ".claude" / "hooks" / "guard_chain.py"

if not HOOK.exists():
    pytest.fail(f"Hook not found: {HOOK}. The .claude folder must sit at the repository root.",
                pytrace=False)


def run(tool_input, tool="Bash"):
    event = {"hook_event_name": "PreToolUse", "tool_name": tool, "tool_input": tool_input,
             "cwd": "C:/Users/demo/OneDrive/Área de Trabalho/milestone-escrow"}
    result = subprocess.run([sys.executable, str(HOOK)], capture_output=True,
                            input=json.dumps(event, ensure_ascii=False).encode("utf-8"))
    return result.returncode, result.stderr.decode("utf-8", errors="replace")


def run_command(command, tool="Bash"):
    return run({"command": command}, tool)


ALLOWED = [
    "forge build",
    "forge build --sizes",
    "forge test -vvv",
    "forge test --match-contract MilestoneEscrowTest --gas-report",
    "forge fmt --check",
    "forge coverage --report summary",
    "forge snapshot --check",
    "forge inspect MilestoneEscrow storageLayout",
    "forge script script/Deploy.s.sol",
    "forge script script/Deploy.s.sol --rpc-url http://127.0.0.1:8545",
    "forge script script/Deploy.s.sol --rpc-url $SEPOLIA_RPC_URL",
    "forge test --fork-url sepolia",
    "forge install foundry-rs/forge-std@v1.18.0",
    "forge --version",
    "cast call 0xabc 'balanceOf(address)(uint256)' 0xdef --rpc-url sepolia",
    "cast balance 0xabc --rpc-url http://localhost:8545",
    "cast receipt 0x123 --rpc-url ${SEPOLIA_RPC_URL}",
    "cast chain-id --rpc-url $env:SEPOLIA_RPC_URL",
    "cast sig 'fund(uint256)'",
    "cast abi-encode 'f(uint256)' 1",
    "cast keccak hello",
    "cast to-wei 1 ether",
    "cast rpc eth_blockNumber --rpc-url http://127.0.0.1:8545",
    "anvil",
    "anvil --port 8546",
    "anvil --fork-url https://ethereum-sepolia-rpc.publicnode.com",
    "python -m pytest tests -q",
    "git status",
    "set -euo pipefail",
    "export FOUNDRY_PROFILE=ci",
    "env FOUNDRY_PROFILE=ci forge test",
    "cat .env.example",
    "Get-Content .env.example",
    "git diff -- foundry.toml",
]

BLOCKED = [
    ("forge script script/Deploy.s.sol --broadcast", "workflow"),
    ("forge script script/Deploy.s.sol --rpc-url sepolia --broadcast", "workflow"),
    ("forge script script/Deploy.s.sol --resume", "workflow"),
    ("forge create src/MilestoneEscrow.sol:MilestoneEscrow", "deploys"),
    ("forge verify-contract 0xabc MilestoneEscrow --chain sepolia", "block explorer"),
    ("forge script script/Deploy.s.sol --private-key 0x01", "key"),
    ("forge script script/Deploy.s.sol --account deployer", "key"),
    ("forge script script/Deploy.s.sol --keystore ~/.foundry/keystores/x", "key"),
    ("forge script script/Deploy.s.sol --mnemonic 'test test'", "key"),
    ("forge script script/Deploy.s.sol --ledger", "key"),
    ("forge test --fork-url https://eth-mainnet.g.alchemy.com/v2/abc", "testnet only"),
    ("forge test --fork-url=https://mainnet.infura.io/v3/x", "testnet only"),
    ("forge script script/Deploy.s.sol --rpc-url mainnet", "testnet only"),
    ("forge script script/Deploy.s.sol --chain 1", "testnet only"),
    ("cast call 0xabc 'f()' --rpc-url https://ethereum.publicnode.com", "testnet only"),
    ("anvil --fork-url https://cloudflare-eth.com", "testnet only"),
    ("cast send 0xabc 'approve(address,uint256)' 0xdef 1 --rpc-url sepolia", "sends a transaction"),
    ("cast publish 0xf86c", "broadcasts"),
    ("cast mktx 0xabc 'f()'", "signs"),
    ("cast wallet new", "keys"),
    ("cast wallet address --private-key 0x01", "key"),
    ("cast wallet private-key --mnemonic 'a b c'", "key"),
    ("cast wallet import deployer --interactive", "key"),
    ("cast rpc eth_sendRawTransaction 0xf86c --rpc-url sepolia", "sends or signs"),
    ("cat .env", "secrets"),
    ("cat ./.env.local", "secrets"),
    ("type .env", "secrets"),
    ("Get-Content .env", "secrets"),
    ("grep RPC .env", "secrets"),
    ("cp .env /tmp/x", "secrets"),
    ("source .env && forge test", "secrets"),
    ("ls ~/.foundry/keystores", "secrets"),
    ("cat ~/.foundry/keystores/deployer", "secrets"),
    ("echo $PRIVATE_KEY", "private key"),
    ("echo $env:PRIVATE_KEY", "private key"),
    ("PRIVATE_KEY=0x01 forge script script/Deploy.s.sol", "secret"),
    ("env", "environment"),
    ("printenv", "environment"),
    ("set", "environment"),
    ("export -p", "environment"),
    ("Get-ChildItem env:", "environment"),
    ("gci Env:", "environment"),
    ("forge build && forge script script/Deploy.s.sol --broadcast", "workflow"),
    ("forge.exe create src/A.sol:A", "deploys"),
]


@pytest.mark.parametrize("command", ALLOWED)
def test_allowed(command):
    code, err = run_command(command)
    assert code == 0, err


@pytest.mark.parametrize("command, reason", BLOCKED)
def test_blocked(command, reason):
    code, err = run_command(command)
    assert code == 2, f"not blocked: {command}"
    assert reason in err, err


def test_powershell_is_checked_too():
    assert run_command("forge create src/A.sol:A", tool="PowerShell")[0] == 2


@pytest.mark.parametrize("path", [".env", "C:\\repo\\.env", "/repo/.env.sepolia",
                                  "/home/u/.foundry/keystores/deployer"])
def test_reading_a_secret_file_is_blocked(path):
    assert run({"file_path": path}, tool="Read")[0] == 2


@pytest.mark.parametrize("path", [".env.example", "src/MilestoneEscrow.sol", "foundry.toml"])
def test_reading_project_files_is_allowed(path):
    assert run({"file_path": path}, tool="Read")[0] == 0


def test_grep_inside_a_secret_file_is_blocked():
    assert run({"pattern": "RPC", "path": ".env"}, tool="Grep")[0] == 2


def test_other_tools_are_not_its_business():
    assert run({"command": "forge create src/A.sol:A"}, tool="Write")[0] == 0


def test_unreadable_input_blocks():
    result = subprocess.run([sys.executable, str(HOOK)], capture_output=True, input=b"not json")
    assert result.returncode == 2
