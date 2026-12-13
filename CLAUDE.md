# Milestone Escrow — instructions for Claude Code

A Solidity escrow that releases a consulting project's payment milestone by milestone.
Testnet only (Sepolia), not audited. Design doc: "CSLLABS · Escrow por marcos (Solidity)".

## Guardrails — read these first

> **1. Testnet only.** No mainnet RPC, fork or chain id, ever. Local nodes (anvil) and Sepolia only.
>
> **2. Keys stay out of reach.** Never read, print or set a private key, mnemonic, keystore or
> `.env` file. `.env.example` holds the variable names, with no values.
>
> **3. No transactions from the agent.** No `forge script --broadcast`, `forge create`,
> `forge verify-contract`, `cast send`, `cast publish`, `cast mktx` or `cast wallet`.
> Deploys run only in the GitHub deploy workflow, after the consultant's approval (M5).
>
> **4. Tests prove the rules.** Every rule of the contract has a test; money rules have fuzz and
> invariant tests. CI runs them on every pull request.
>
> **5. A person approves.** Changes reach `main` only through a pull request the consultant merges.

Guardrails 1–3 are enforced by `.claude/hooks/guard_chain.py` (run before every Bash, PowerShell,
Read and Grep call) and proven by `tests/test_guard_chain.py`. Do not weaken the hook or
`.claude/settings.json`; if a blocked command seems necessary, stop and ask the consultant.

## Conventions

- Compiler pinned: `pragma solidity 0.8.30;` exactly (no `^`), the same as `foundry.toml`.
- Dependencies: forge-std and OpenZeppelin Contracts as git submodules in `lib/`, pinned by tag.
- Money moves with pull payments: balances are credited, each party withdraws its own.
- Checks-effects-interactions in every function that moves tokens, plus `ReentrancyGuard`.
  `SafeERC20` for every token transfer. No owner with power over funds; no proxy.
- Every state change emits an event.
- Custom errors, not revert strings.
- Tests in `test/`: unit tests per function and per error path, fuzz tests for amounts and
  deadlines, invariant tests for the money rules.
- Before every commit: `forge fmt`, `forge build`, `forge test`, `python -m pytest tests -q`.
- A change that moves money needs an invariant in `test/invariant/` or a reason it is covered.
- Keep `src/` at 100% coverage; refresh `.gas-snapshot` when gas changes on purpose.
- A Slither exclusion (`// slither-disable-next-line`) needs its reason on the line above and a
  row in `docs/security.md`.
- Language of code, comments and docs: English.
