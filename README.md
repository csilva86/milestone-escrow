# Milestone Escrow

A Solidity escrow for consulting projects paid by milestones. The client deposits the whole
amount up front; each milestone is released to the consultant only after the client approves it,
after 14 days without an answer, or after an arbiter's ruling.

> **Testnet only, not audited.** This is a portfolio project: it runs on Sepolia with a test
> stablecoin. Do not use it with real money.

**Status:** M5, testnet (deploy to Sepolia through an approved workflow, with a demo agreement).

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

## Stack

Solidity 0.8.30 · Foundry · OpenZeppelin Contracts · Slither · Sepolia (M5) ·
GitHub Actions · Claude Code with a guard hook

## Roadmap

- [x] M0 · Foundation: repository, Foundry, hook and its tests, CI
- [x] M1 · Agreement: create, accept, fund, cancel; test stablecoin
- [x] M2 · Milestones: submit, approve, timeout release, withdraw, events
- [x] M3 · Disputes: dispute, arbiter ruling, full access control
- [x] M4 · Security proof: fuzz, invariants, Slither, gas report, coverage
- [ ] M5 · Testnet: deploy to Sepolia through an approved workflow, verified source
- [ ] M6 · Showcase: guardrails in action, portfolio site

## Run it

```
forge build
forge test
python -m pytest tests -q
```

Setup from scratch: [docs/setup.md](docs/setup.md).

## License

MIT
