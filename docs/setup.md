# Setup

Runbooks per milestone, for the consultant (Windows, PowerShell). Claude Code never runs the
steps that touch keys or the chain.

## M0 · Foundation

**1. Install Foundry (once).** Download `foundry_stable_win32_amd64.zip` from
<https://github.com/foundry-rs/foundry/releases/tag/stable>, extract `forge.exe`, `cast.exe`,
`anvil.exe` and `chisel.exe` to a folder such as `C:\Tools\foundry`, and add that folder to your
user `Path`. In a new terminal:

```powershell
forge --version   # 1.5 or later
```

**2. Create the repository.** On GitHub: New repository → `milestone-escrow`, public, with no
README, .gitignore or license (they come from this repo). Then clone it next to the other projects:

```powershell
cd "C:\Users\csilv\OneDrive\Área de Trabalho\OldDKT\Página Empresa\ItensPagina\GitHub"
git clone https://github.com/csilva86/milestone-escrow.git
cd milestone-escrow
```

**3. Add the M0 files.** Extract the M0 zip into the clone with `Expand-Archive` (Windows
"Extract All" adds a subfolder):

```powershell
Expand-Archive -Path "<path to>\milestone-escrow-M0.zip" -DestinationPath . -Force
```

**4. Install the dependencies (pinned tags).**

```powershell
forge install foundry-rs/forge-std@v1.18.0 OpenZeppelin/openzeppelin-contracts@v5.7.0
```

**5. Check everything locally.**

```powershell
forge fmt --check
forge build
forge test
python -m pip install -r requirements-dev.txt
python -m pytest tests -q
```

`forge build` and `forge test` say "Nothing to compile" until M1 adds the contract; that is
expected. pytest runs the hook and repository tests.

**6. Commit and push.**

```powershell
git add -A
git commit -m "M0: foundation - Foundry, guard hook and its tests, CI"
git push -u origin main
```

On GitHub → Actions, the CI run must show three green jobs: guardrails, contracts, secrets.

**7. Protect main.** Settings → Rules → Rulesets → New branch ruleset: target `main`, require a
pull request before merging, require status checks `guardrails`, `contracts` and `secrets`.
From M1 on, every change arrives through a pull request.

## M1 · Agreement

From here on, every milestone arrives through a pull request.

```powershell
git checkout -b m1-agreement
# the M1 files are already in the folder
forge fmt --check
forge build
forge test
python -m pytest tests -q
git add -A
git commit -m "M1: agreement - create, accept, fund, cancel; test stablecoin"
git push -u origin m1-agreement
```

On GitHub, open the pull request, wait for the three checks (guardrails, contracts, secrets),
then merge it and update your local main:

```powershell
git checkout main
git pull
```

What M1 adds:

- `src/MilestoneEscrow.sol`: `createAgreement`, `accept`, `fund`, `cancel`, and the views
  `getAgreement` and `milestoneAmounts`.
- `src/test/MockUSDC.sol`: a test stablecoin with 6 decimals that anyone can mint (no value).
- `test/MilestoneEscrow.Agreement.t.sol`: a unit test per rule and per error path, plus a fuzz
  test of the total; `test/mocks/FeeOnTransferToken.sol` proves fee-taking tokens are refused.

## M2 · Milestones

```powershell
git checkout main
git pull
git checkout -b m2-milestones
# the M2 files are already in the folder
forge fmt --check
forge build
forge test
python -m pytest tests -q
git add -A
git commit -m "M2: milestones - submit, approve, release after the response window, withdraw"
git push -u origin m2-milestones
```

Open the pull request, wait for the three checks, merge, then `git checkout main` and `git pull`.

What M2 adds:

- `submitMilestone` (consultant), `approveMilestone` (client) and `claimAfterTimeout`
  (consultant, 14 days after a submission with no answer). Milestones go in order: only the
  first one not yet released is in play.
- Pull payments: a release credits `withdrawable[token][consultant]`; `withdraw(token)` sends it.
  No release moves tokens by itself.
- The last release completes the agreement. Views: `currentMilestone`, `getMilestone`,
  `heldAmount`.
- `test/MilestoneEscrow.Milestones.t.sol`: each rule and error path, the window edge to the
  second, and a fuzz test of the whole flow that pays exactly the total, once.

## M3 · Disputes

```powershell
git checkout main
git pull
git checkout -b m3-disputes
# the M3 files are already in the folder
forge fmt --check
forge build
forge test
python -m pytest tests -q
git add -A
git commit -m "M3: disputes - dispute within the window, arbiter ruling within 24 hours, access matrix"
git push -u origin m3-disputes
```

Open the pull request, wait for the three checks, merge, then `git checkout main` and `git pull`.

What M3 adds:

- `disputeMilestone` (client): only on a submitted milestone and only before its 14-day window
  closes. A disputed milestone cannot be approved, released by timeout or followed by the next
  submission until the arbiter rules.
- `resolveDispute(id, payConsultant)` (arbiter, within 24 hours of the dispute): credits the
  consultant or refunds the client. The arbiter never receives funds.
- `refundAfterRulingWindow` (anyone, once the 24 hours pass with no ruling): applies the default
  ruling, a refund to the client, so no agreement waits on a missing arbiter.
- `test/MilestoneEscrow.Disputes.t.sol`: each rule, the window edge, a fuzz test that every mix of
  outcomes splits exactly the deposit, and an access matrix: every function refuses every role
  but its own.
- `.gitattributes`: LF line endings everywhere, so Windows checkouts stop warning about CRLF.

## M4 · Security proof

```powershell
git checkout main
git pull
git checkout -b m4-security
# the M4 files are already in the folder
forge fmt --check
forge build
forge test
python -m pytest tests -q
git add -A
git commit -m "M4: security proof - invariants, Slither, coverage gate, gas report"
git push -u origin m4-security
```

`forge test` now takes about half a minute locally (invariants: 256 sequences of 200 calls) and
about four minutes in CI (1,000 sequences of 300 calls).

**After the merge, add the new checks to the ruleset:** Settings → Rules → Rulesets → the `main`
ruleset → Require status checks: add `coverage` and `slither` beside `guardrails`, `contracts`
and `secrets`.

What M4 adds:

- `test/invariant/`: a handler that drives the escrow with random calls, and five invariants on
  the money rules. See [security.md](security.md).
- CI job `coverage`: fails below 100% of lines, branches and functions for `src/` contracts.
- CI job `slither`: static analysis; any finding fails. Accepted exclusions carry their reason in
  the code.
- Gas: `.gas-snapshot` holds the gas of each unit test; every CI run lists what went up or down in
  the job summary. After a change that alters gas on purpose, refresh it with
  `forge snapshot --no-match-contract Invariant --no-match-test testFuzz` and commit it.
- `docs/security.md`: what is proven, how, and the known limitations.

Optional, to run Slither locally: `python -m pip install slither-analyzer==0.11.6`, then
`slither . --exclude-dependencies`.

## M5 · Testnet (Sepolia)

The deploy workflow must be on `main` before it can run, so merge M5 first:

```powershell
git checkout main
git pull
git checkout -b m5-testnet
# the M5 files are already in the folder
forge fmt --check
forge build
forge test
python -m pytest tests -q
git add -A
git commit -m "M5: testnet - deploy workflow with approval, deploy and demo scripts"
git push -u origin m5-testnet
```

Open the pull request, wait for the five checks, merge, then `git checkout main` and `git pull`.

Then prepare the deploy. **Claude Code never does these steps** (guardrails 2 and 3).

**1. A wallet for testing only.** In your own terminal:

```powershell
cast wallet new
```

Keep the address and the private key in your password manager. Never put the key in a file in
this folder, and never use this wallet for anything with real value.

**2. Sepolia ETH for that address.** About 0.05 Sepolia ETH covers the deploy and the demo. A
faucet that needs only a Google sign-in: Google Cloud Web3 faucet (Ethereum Sepolia). Most others
ask for a mainnet balance on the same address.

**3. An RPC URL** for Sepolia, for example `https://ethereum-sepolia-rpc.publicnode.com`, or one
from Alchemy or Infura.

**4. An Etherscan API key:** etherscan.io → sign in → API Keys → Add. One key works for Sepolia.

**5. The `sepolia` environment.** GitHub → the repository → Settings → Environments → New
environment `sepolia`:

- Required reviewers: yourself (leave "Prevent self-review" unchecked).
- Deployment branches and tags: Selected branches → `main`.
- Environment secrets: `SEPOLIA_RPC_URL`, `DEPLOYER_PRIVATE_KEY` (the test wallet's key, with
  `0x`), `ETHERSCAN_API_KEY`. Paste each value with no quotes and no trailing space.

**6. Run it.** Actions → Deploy to Sepolia → Run workflow (branch `main`, demo checked) → the run
waits for your approval → Review deployments → Approve. The job summary lists the two addresses
with Etherscan links, and the JSON for `deployments/sepolia.json`.

What M5 adds:

- `.github/workflows/deploy.yml`: the only workflow that broadcasts. By hand, from `main`, in the
  `sepolia` environment with approval; tests run first; the chain must answer 11155111; every
  contract is verified on Etherscan; the key reaches only the two steps that broadcast.
- `script/Deploy.s.sol`: deploys `MilestoneEscrow` and `MockUSDC`. Reverts on any chain but
  Sepolia or a local node.
- `script/Demo.s.sol` and `script/DemoActor.sol`: one whole agreement on Sepolia (create, accept,
  fund, approve milestone 1, dispute milestone 2, arbiter refunds, both withdraw). Three small
  contract wallets play client, consultant and arbiter, so one test key runs it.
- `test/Scripts.t.sol` and new repository tests: the scripts work and refuse other chains; the
  workflow keeps its rules.
