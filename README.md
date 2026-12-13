# Milestone Escrow

A Solidity escrow for consulting projects paid by milestones. The client deposits the whole
amount up front; each milestone is released to the consultant only after the client approves it,
after 14 days without an answer, or after an arbiter's ruling.

> **Testnet only, not audited.** This is a portfolio project: it runs on Sepolia with a test
> stablecoin. Do not use it with real money.

**Status:** M2, milestones (submit, approve, release after 14 days, withdraw).

## Guardrails

| # | Guardrail | Enforced by |
| --- | --- | --- |
| 1 | Testnet only | Claude Code hook; no workflow names mainnet (tested) |
| 2 | Keys stay out of reach | Hook and deny list; `.gitignore`; gitleaks in CI; `fs_permissions = []` |
| 3 | No transactions from the agent | Hook blocks broadcast, deploy, verify and wallet commands |
| 4 | Tests prove the rules | Unit, fuzz and invariant tests in CI on every pull request |
| 5 | A person approves | Changes reach `main` only through a merged pull request |

## Stack

Solidity 0.8.30 · Foundry · OpenZeppelin Contracts · Slither (M4) · Sepolia (M5) ·
GitHub Actions · Claude Code with a guard hook

## Roadmap

- [x] M0 · Foundation: repository, Foundry, hook and its tests, CI
- [x] M1 · Agreement: create, accept, fund, cancel; test stablecoin
- [x] M2 · Milestones: submit, approve, timeout release, withdraw, events
- [ ] M3 · Disputes: dispute, arbiter ruling, full access control
- [ ] M4 · Security proof: fuzz, invariants, Slither, gas report, coverage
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
