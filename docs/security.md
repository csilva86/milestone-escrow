# Security report

What is proven about `MilestoneEscrow`, how, and what is not. **Testnet only, not audited.**

## Money rules, proven by invariant tests

`test/invariant/` drives the escrow with random sequences of calls from 3 clients, 3 consultants,
3 arbiters and a stranger: create, fund, cancel, submit, approve, release by timeout, dispute,
rule, refund after the ruling window, withdraw, and time jumps inside and past every window.
After every call, these must hold (CI: 1,000 sequences of 300 calls each):

| Invariant | Meaning |
| --- | --- |
| `balanceIsHeldPlusWithdrawable` | Every token the escrow holds is either still held in an agreement or credited to someone and not yet withdrawn. |
| `depositsMinusWithdrawalsEqualBalance` | Money in minus money out equals the balance: nothing leaks, nothing is created. |
| `arbitersNeverReceiveFunds` | No arbiter is ever credited or paid. |
| `eachAgreementAddsUp` | In every agreement, settled plus open milestones equal the total, milestones settle in order and at most once, and the agreement is completed exactly when the last one settles. |
| `strangersNeverSucceed` | Someone with no role never gets a role's function through, and is never credited. |

The invariants were checked against planted bugs: crediting a refund to the arbiter, and crediting
the consultant one unit more than the milestone. Both were caught.

## Unit and fuzz tests

- A test for every rule and every error path (M1–M3), with every time window tested to the second.
- An access matrix: every state-changing function, called by every role that is not its own,
  reverts with that function's role error.
- Fuzz tests: totals for 2–10 milestones of random amounts; the whole flow with any mix of
  approvals and timeouts pays exactly the total once; any mix of outcomes, including disputes and
  the arbiter's timeout, splits exactly the deposit; fee-on-transfer tokens are refused.

## Coverage

CI fails below 100% of lines, branches and functions for every contract under `src/`
(test helpers in `src/test/` excluded): `.github/scripts/coverage_gate.py`, itself tested in
`tests/test_coverage_gate.py`.

## Static analysis (Slither)

CI runs Slither 0.11.6 and fails on any finding (`--fail-pedantic`). Current result: 0 findings.

Excluded findings, each marked in the code with its reason on the line above:

| Detector | Where | Why it is accepted |
| --- | --- | --- |
| `timestamp` | `claimAfterTimeout`, `disputeMilestone`, `resolveDispute`, `refundAfterRulingWindow` | The windows are 24 hours and 14 days; a block producer can move `block.timestamp` by seconds only. |

## Design choices that remove whole classes of bugs

- **Pull payments:** no release or refund moves tokens; each party withdraws its own balance.
- **Checks-effects-interactions** plus `ReentrancyGuard` on `fund` and `withdraw`, the only
  functions that move tokens. `SafeERC20` for every transfer.
- **No owner, no proxy, no admin function:** nobody can move funds outside the agreement's rules,
  and the code the parties agreed to is the code that runs.
- **Fixed roles per agreement**, set at creation and never changed.
- **Exact compiler version** (0.8.30) with built-in overflow checks.

## Deployment

- Only `.github/workflows/deploy.yml` broadcasts, by hand, from `main`, after the consultant's
  approval in the `sepolia` environment. Repository tests keep it that way.
- Two chain checks: the workflow refuses an RPC that is not chain 11155111, and both scripts revert
  on any chain but Sepolia or a local node.
- The deployer is a test-only wallet whose key lives only in the environment's secrets. It owns
  nothing in the escrow: the contract has no owner.

## Known limitations

- **The arbiter's default is a refund.** If the arbiter misses the 24-hour deadline, anyone can
  refund the milestone to the client. A client who disputes without reason gains if the arbiter
  is absent.
- **One ERC-20 per agreement; fee-on-transfer tokens are refused.** Rebasing tokens or tokens
  that can block transfers (blocklists, pauses) are not supported.
- **Not audited.** Testnet only.
