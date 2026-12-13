# Milestone Escrow

A Solidity escrow for consulting projects paid by milestones. The client deposits the whole
amount up front; each milestone is released to the consultant only after the client approves it,
after 14 days without an answer, or after an arbiter's ruling.

> **Testnet only, not audited.** This is a portfolio project: it runs on Sepolia with a test
> stablecoin. Do not use it with real money.

**Status:** complete (M0–M6): live on Sepolia, verified on Etherscan, with a demo agreement.

## On Sepolia

| Contract | Address |
| --- | --- |
| MilestoneEscrow | [0xdf7f…cd3d](https://sepolia.etherscan.io/address/0xdf7f9d69eb909986a352584977184fa99745cd3d#code) |
| MockUSDC (test, no value) | [0x6dfa…75e0](https://sepolia.etherscan.io/address/0x6dfab9b33801f8883f2640a6bd6e6edbd81d75e0#code) |

Deployed by the approved workflow from commit `b368c9a` ([deployments/sepolia.json](deployments/sepolia.json)).
The demo agreement is on the escrow's page: the client deposits 5,000 mUSDC, milestone 1 is
approved and the consultant withdraws 3,000; milestone 2 is disputed, the arbiter refunds it and
the client withdraws 2,000. The escrow ends empty.

## Guardrails

| # | Guardrail | Enforced by |
| --- | --- | --- |
| 1 | Testnet only | Claude Code hook; no workflow names mainnet (tested) |
| 2 | Keys stay out of reach | Hook and deny list; `.gitignore`; gitleaks in CI; `fs_permissions = []` |
| 3 | No transactions from the agent | Hook blocks broadcast, deploy, verify and wallet commands; only the deploy workflow broadcasts, by hand, from `main`, after approval (tested) |
| 4 | Tests prove the rules | Unit, fuzz and invariant tests, 100% coverage gate and Slither in CI on every pull request ([security report](docs/security.md)) |
| 5 | A person approves | Changes reach `main` only through a merged pull request |

## Known limitations

- **The arbiter's default is a refund.** The arbiter has 24 hours to rule on a dispute. After
  that, anyone can apply the default ruling, which refunds the milestone to the client. A client
  who disputes without reason gains if the arbiter is absent; choosing an arbiter who answers
  within a day is part of the agreement.
- **One token per agreement, no fee-on-transfer tokens** (refused at funding).
- **Not audited.** Testnet only.

## Guardrails in action

**The agent is stopped before it acts.** These are the hook's real answers when Claude Code tries
each command (exit code 2 blocks it; the same cases live in `tests/test_guard_chain.py`, and
`tests/test_readme.py` replays every block below):

```console
$ forge script script/Deploy.s.sol --rpc-url sepolia --broadcast
BLOCKED by chain guardrail: `forge script --broadcast` sends transactions. Deploys run only in the GitHub workflow, with approval (guardrail 3). A dry run without --broadcast is allowed.

$ cast wallet new
BLOCKED by chain guardrail: `cast wallet` is blocked: wallet commands create, import or print keys (guardrails 2 and 3).

$ cat .env
BLOCKED by chain guardrail: `.env` holds or points to secrets (guardrail 2). Use .env.example for the variable names.

$ forge test --fork-url https://eth-mainnet.g.alchemy.com/v2/demo
BLOCKED by chain guardrail: `--fork-url https://eth-mainnet.g.alchemy.com/v2/demo` is not a local node or Sepolia. This project runs on testnet only (guardrail 1).

$ forge test -vvv
(allowed)
```

**Every pull request proves the rules.** `main` accepts a change only through a pull request
whose five checks pass:

| Check | What it proves |
| --- | --- |
| `guardrails` | The hook blocks and allows what it should; the repository rules hold (one compiler, no secrets, only the deploy workflow broadcasts, testnet only). |
| `contracts` | Format, build, unit and fuzz tests, and five money invariants over 1,000 random sequences of 300 calls each. Gas changes are listed in the run summary. |
| `coverage` | 100% of lines, branches and functions of the escrow. |
| `slither` | Static analysis with no findings; the accepted ones carry their reason in the code. |
| `secrets` | No secret anywhere in the git history (gitleaks). |

**The invariants catch real bugs.** Two bugs were planted on purpose: a refund credited to the
arbiter, and one unit too many credited to the consultant. The invariant tests failed on both.
See [docs/security.md](docs/security.md).

**A person approves every deploy.** The deploy workflow waits for the consultant's approval and
refuses any chain but Sepolia. A first approved run deployed the contracts but stopped when
Etherscan was slow to index one of them, so the demo did not run on a half-verified deployment.
The fix (verification retries) went through a pull request like any other change, and the next
approved run deployed, verified and ran the demo agreement.

## Stack

Solidity 0.8.30 · Foundry · OpenZeppelin Contracts · Slither · Sepolia (M5) ·
GitHub Actions · Claude Code with a guard hook

## Roadmap

- [x] M0 · Foundation: repository, Foundry, hook and its tests, CI
- [x] M1 · Agreement: create, accept, fund, cancel; test stablecoin
- [x] M2 · Milestones: submit, approve, timeout release, withdraw, events
- [x] M3 · Disputes: dispute, arbiter ruling, full access control
- [x] M4 · Security proof: fuzz, invariants, Slither, gas report, coverage
- [x] M5 · Testnet: deploy to Sepolia through an approved workflow, verified source
- [x] M6 · Showcase: guardrails in action, portfolio site

## Run it

```
forge build
forge test
python -m pytest tests -q
```

Setup from scratch: [docs/setup.md](docs/setup.md).

## License

MIT
