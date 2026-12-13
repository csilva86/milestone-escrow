"""
Repository rules that keep the guardrails true as the project grows.
- Guardrail 1 (testnet only) and 3 (no transactions from the agent): no workflow broadcasts
  outside the deploy workflow, and none names mainnet.
- Guardrail 2 (keys out of reach): no secret file is tracked, .gitignore keeps them out,
  tests and scripts cannot read files.
- Reproducible bytecode: one exact compiler version, the same in foundry.toml and every pragma.
"""
import pathlib
import re
import subprocess
import tomllib

import yaml

ROOT = pathlib.Path(__file__).resolve().parents[1]
FOUNDRY = tomllib.loads((ROOT / "foundry.toml").read_text(encoding="utf-8"))
SOLC = FOUNDRY["profile"]["default"]["solc_version"]
WORKFLOWS = sorted((ROOT / ".github" / "workflows").glob("*.yml"))
DEPLOY_WORKFLOW = "deploy.yml"  # M5: the only workflow allowed to broadcast


def tracked_files():
    try:
        out = subprocess.run(["git", "ls-files", "--cached", "--others", "--exclude-standard"],
                             cwd=ROOT, capture_output=True, text=True, check=True).stdout
        return [ROOT / p for p in out.splitlines() if p]
    except (subprocess.CalledProcessError, FileNotFoundError):
        return [p for p in ROOT.rglob("*") if p.is_file() and "lib" not in p.parts
                and ".git" not in p.parts]


def solidity_sources():
    return [p for p in ROOT.glob("*/**/*.sol") if p.parts[len(ROOT.parts)] in ("src", "test", "script")]


def test_compiler_is_one_exact_version():
    assert re.fullmatch(r"0\.8\.\d+", SOLC), f"solc_version must be exact, got {SOLC!r}"


def test_every_pragma_matches_the_pinned_compiler():
    for path in solidity_sources():
        if "/lib/" in path.as_posix():
            continue
        pragmas = re.findall(r"pragma solidity ([^;]+);", path.read_text(encoding="utf-8"))
        assert pragmas, f"{path.name}: no pragma"
        assert all(p.strip() == SOLC for p in pragmas), \
            f"{path.name}: pragma {pragmas} must be exactly {SOLC} (no ^ or ranges)"


def test_tests_and_scripts_cannot_read_files():
    assert FOUNDRY["profile"]["default"].get("fs_permissions") == []


def test_no_secret_file_is_tracked():
    secret = re.compile(r"(^|/)\.env($|\.(?!example$))|\.key$|keystore", re.IGNORECASE)
    found = [p.relative_to(ROOT).as_posix() for p in tracked_files()
             if secret.search(p.relative_to(ROOT).as_posix())]
    assert not found, f"secret files would reach git: {found}"


def test_gitignore_keeps_secrets_out():
    lines = (ROOT / ".gitignore").read_text(encoding="utf-8").splitlines()
    for entry in (".env", ".env.*", "!.env.example", "broadcast/"):
        assert entry in lines, f".gitignore must list {entry}"


def test_env_example_holds_names_only():
    for line in (ROOT / ".env.example").read_text(encoding="utf-8").splitlines():
        if line.strip() and not line.startswith("#"):
            name, _, value = line.partition("=")
            assert value == "", f".env.example: {name} must have no value"
            assert not re.search(r"private|mnemonic", name, re.IGNORECASE), \
                f".env.example: {name}: keys never go in a file, not even by name"


def test_only_the_deploy_workflow_may_broadcast():
    for wf in WORKFLOWS:
        text = wf.read_text(encoding="utf-8")
        if wf.name == DEPLOY_WORKFLOW:
            continue
        for word in ("--broadcast", "--private-key", "cast send", "forge create", "secrets.DEPLOYER"):
            assert word not in text, f"{wf.name}: {word!r} belongs only in {DEPLOY_WORKFLOW}"


def test_no_workflow_names_mainnet():
    for wf in WORKFLOWS:
        text = wf.read_text(encoding="utf-8").lower()
        assert "mainnet" not in text, f"{wf.name} names mainnet (guardrail 1)"


def test_ci_checks_out_submodules_and_runs_every_check():
    ci = yaml.safe_load((ROOT / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8"))
    jobs = ci["jobs"]
    assert {"guardrails", "contracts", "coverage", "slither", "secrets"} <= set(jobs)
    steps = jobs["contracts"]["steps"]
    assert steps[0]["with"]["submodules"] == "recursive"
    commands = " ".join(s.get("run", "") for s in steps)
    for check in ("forge fmt --check", "forge build", "forge test"):
        assert check in commands
    assert ci["permissions"] == {"contents": "read"}


def test_hook_covers_shell_and_file_reads():
    import json
    settings = json.loads((ROOT / ".claude" / "settings.json").read_text(encoding="utf-8"))
    [entry] = settings["hooks"]["PreToolUse"]
    assert set(entry["matcher"].split("|")) >= {"Bash", "PowerShell", "Read", "Grep"}
    assert entry["hooks"][0]["args"] == ["${CLAUDE_PROJECT_DIR}/.claude/hooks/guard_chain.py"]


def test_line_endings_are_lf_everywhere():
    lines = (ROOT / ".gitattributes").read_text(encoding="utf-8").splitlines()
    assert "* text=auto eol=lf" in lines


def test_ci_gates_coverage_and_slither():
    ci = yaml.safe_load((ROOT / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8"))
    coverage = " ".join(s.get("run", "") for s in ci["jobs"]["coverage"]["steps"])
    assert "coverage_gate.py lcov.info --min 100" in coverage
    slither = " ".join(s.get("run", "") for s in ci["jobs"]["slither"]["steps"])
    assert "--fail-pedantic" in slither
    for job in ("coverage", "slither"):
        assert ci["jobs"][job]["steps"][0]["with"]["submodules"] == "recursive"


def test_invariant_runs_are_deeper_in_ci():
    ci = FOUNDRY["profile"]["ci"]["invariant"]
    default = FOUNDRY["invariant"]
    assert ci["runs"] >= default["runs"] and ci["depth"] >= default["depth"]


def test_slither_exclusions_are_explained_where_they_apply():
    source = (ROOT / "src" / "MilestoneEscrow.sol").read_text(encoding="utf-8").splitlines()
    for i, line in enumerate(source):
        if "slither-disable" in line:
            assert source[i - 1].strip().startswith("//") and "slither" not in source[i - 1], \
                f"line {i + 1}: every Slither exclusion needs a reason on the line above"


# ---------------------------------------------------------------- M5: the deploy workflow


def _deploy():
    wf = yaml.safe_load((ROOT / ".github" / "workflows" / DEPLOY_WORKFLOW).read_text(encoding="utf-8"))
    # PyYAML reads the key `on` as the boolean True.
    return wf, wf.get("on", wf.get(True))


def test_deploy_runs_only_by_hand_from_main():
    wf, trigger = _deploy()
    assert set(trigger) == {"workflow_dispatch"}, "deploys never start on push or pull request"
    assert wf["jobs"]["deploy"]["if"] == "github.ref == 'refs/heads/main'"
    assert wf["permissions"] == {"contents": "read"}


def test_deploy_waits_for_approval_in_the_sepolia_environment():
    wf, _ = _deploy()
    assert wf["jobs"]["deploy"]["environment"] == "sepolia"


def test_deploy_checks_the_chain_and_runs_tests_before_broadcasting():
    wf, _ = _deploy()
    runs = [s.get("run", "") for s in wf["jobs"]["deploy"]["steps"]]
    first_broadcast = next(i for i, r in enumerate(runs) if "--broadcast" in r)
    before = " ".join(runs[:first_broadcast])
    assert "forge test" in before
    assert "cast chain-id" in before and "11155111" in before


def test_every_broadcast_verifies_its_contracts():
    wf, _ = _deploy()
    for step in wf["jobs"]["deploy"]["steps"]:
        if "--broadcast" in step.get("run", ""):
            assert "--verify" in step["run"]
            # Etherscan can take minutes to index a new contract: retry for about 5 minutes.
            assert "--retries 15 --delay 20" in step["run"]


def test_the_key_reaches_only_the_steps_that_broadcast():
    wf, _ = _deploy()
    job = wf["jobs"]["deploy"]
    assert "DEPLOYER_PRIVATE_KEY" not in (job.get("env") or {})
    for step in job["steps"]:
        has_key = "DEPLOYER_PRIVATE_KEY" in (step.get("env") or {})
        assert has_key == ("--broadcast" in step.get("run", "")), step.get("name")


def test_deploy_never_uploads_the_cache():
    wf, _ = _deploy()
    for step in wf["jobs"]["deploy"]["steps"]:
        if "upload-artifact" in step.get("uses", ""):
            assert step["with"]["path"].strip() == "broadcast/"


def test_scripts_refuse_any_chain_but_sepolia_or_local():
    for name in ("Deploy.s.sol", "Demo.s.sol"):
        text = (ROOT / "script" / name).read_text(encoding="utf-8")
        assert "11_155_111" in text and "31_337" in text and "revert WrongChain" in text, name


def test_recorded_deployment_is_on_sepolia_and_linked_from_the_readme():
    import json
    dep = json.loads((ROOT / "deployments" / "sepolia.json").read_text(encoding="utf-8"))
    assert dep["chainId"] == 11155111
    readme = (ROOT / "README.md").read_text(encoding="utf-8")
    for name in ("MilestoneEscrow", "MockUSDC"):
        assert re.fullmatch(r"0x[0-9a-f]{40}", dep[name]), name
        assert f"https://sepolia.etherscan.io/address/{dep[name]}" in readme, name
    assert re.fullmatch(r"[0-9a-f]{40}", dep["commit"])
