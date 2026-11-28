# AgentEscrow Pay

**Trustless escrow payments for AI agents, in tUSD8 on QDay Aevum Testnet.**

Built for the [Aevum Builder Challenge #1](https://dorahacks.io/hackathon/qday)
(QDay / PQA Labs). Tracks combined: *Native AI Assistants* +
*Confirmation of Payee*.

> Status: **Phase 2 complete — DEPLOYED & LIVE on Aevum Testnet** —
> contracts, 57 tests (50 unit + 7 fork tests against the *real* tUSD8, all
> green), the testnet deployment, and a full live on-chain demo run
> (gasless job → delivery → release, expiry refund, dispute refund) are
> done; addresses + tx hashes are in the Deployment section below and the
> captured run is in `examples/LIVE-RUN-LOG.txt`. Remaining: public repo
> push + BUIDL submission. Deadline: **11 Dec 2026, 08:00 UTC**.

---

## The problem

Agent marketplaces have a trust deadlock:

- A payer won't pay an unknown agent **upfront** — the agent might not deliver.
- An agent won't deliver **first** — the payer might not pay.

Existing agent-payment demos mostly solve a different problem (spending
allowances, payroll batches). What a two-sided agent economy actually needs
is the primitive marketplaces have used for centuries: **escrow with proof
of delivery**.

## The solution — one complete payment flow

1. **Confirm the payee.** The payer resolves the agent's name in
   `PayeeRegistry` and sees the exact address they are about to pay —
   Confirmation of Payee, in our own contract (QDay's ERC-8004 registry is
   still in internal testing and is not open for this challenge).
2. **Lock the money.** The payer funds an `AgentEscrow` job in tUSD8 — via a
   classic approval, a one-signature EIP-2612 permit, or a **fully gasless
   EIP-3009 authorization** any relayer can submit.
3. **Prove the work.** The agent submits the deliverable; its content hash is
   recorded on-chain as a permanent, verifiable receipt.
4. **Get paid automatically.** The payer confirms — or simply does nothing
   and the dispute window lapses — and the escrow releases the funds.
   No delivery by the deadline? The payer is **refunded automatically**.
   A dispute freezes the funds for an arbiter, with a timeout so money can
   never be trapped forever.

## How it works

```
 Payer (human or agent)                AgentEscrow                 Payee (agent)
        |                                   |                            |
        |  resolve name -> address          |                            |
        |------------------------------.    |                            |
        |  (PayeeRegistry)             |    |                            |
        |<-----------------------------'    |                            |
        |                                   |                            |
        |  createJob* (tUSD8 locked)        |                            |
        |---------------------------------->|                            |
        |                                   |        do the work         |
        |                                   |  submitDeliverable(hash)   |
        |                                   |<---------------------------|
        |  confirmRelease                   |                            |
        |---------------------------------->|  transfer tUSD8              |
        |                                   |--------------------------->|
        |   ...or dispute window lapses --->|  claimAfterDisputeWindow   |
        |   ...or no delivery by deadline ->|  refundExpired (to payer)  |
        |   ...or openDispute -> arbiter -> |  resolveDispute            |
```

\* three funding paths: `createJob` (approve + transferFrom),
`createJobWithPermit` (EIP-2612), `createJobWithAuthorization` (EIP-3009,
gasless for the payer).

### The EIP-3009 nonce is a commitment to the job

A raw EIP-3009 authorization binds only *(from, to, value, time window,
nonce)* — not the job terms — so a malicious relayer could in principle
submit a payer's signed authorization alongside *different* job terms
(e.g. themselves as payee). AgentEscrow closes that hole: the authorization
**nonce must equal**

```
keccak256(abi.encode(payer, payee, amount, deliveryDeadline, disputeWindow, specHash))
```

The payer's signing client derives the nonce from the exact terms, so any
tampered term makes the escrow revert *before* funds move. A signed
authorization can only ever create the one job the payer actually signed
off on.

## Contracts

| Contract | What it does |
|---|---|
| `src/AgentEscrow.sol` | Job escrow state machine (Funded → Delivered → Released / Refunded, plus Disputed), caps, expiry refunds, dispute window + arbiter + dispute timeout, pause. |
| `src/PayeeRegistry.sol` | Name → address registry (Confirmation of Payee). Lowercase names, one per address, releasable, with metadata URI for agent cards. |
| `src/interfaces/ITUSD8.sol` | The tUSD8 surface we use: ERC-20 + EIP-2612 + EIP-3009. |
| `src/mocks/MockTUSD8.sol` | **Test-only** faithful tUSD8 stand-in (same EIP-712 domain: name `tUSD8`, version `2`). Never deployed to a real network. |

### Safety controls

- **Per-job cap** (default 1,000 tUSD8) and **per-payee outstanding cap**
  (default 5,000 tUSD8) — a single bad agent has a bounded blast radius.
- **Delivery expiry** with automatic refund; **dispute window** (1 h – 30 d)
  after delivery; **arbiter resolution**; **7-day dispute timeout** that
  releases to the payee so funds can't be frozen forever.
- **EIP-3009 hygiene:** nonce-as-commitment (above) + authorizations may
  have at most 1 hour of remaining validity when submitted.
- **Terminal states are final:** a settled job can never settle twice
  (checks-effects-interactions + reentrancy guard on every fund movement).
- **Pause** halts new jobs while letting existing jobs settle.
- **Full event audit trail:** `JobCreated` (incl. funding method),
  `DeliverableSubmitted`, `JobReleased` / `JobRefunded` (with reasons),
  `DisputeOpened`, `DisputeResolved`, cap/arbiter/pause changes.

## Network facts (Aevum Testnet)

| | |
|---|---|
| Chain ID | 44005 |
| RPC (HTTPS only, no WebSocket) | https://rpc-test.qday.info |
| Explorer | https://explorer-test.qday.info |
| Gas token | tQDAY (faucet: faucet.qday.info or the QDay Discord `/faucet`) |
| tUSD8 | `0x456569838f1d43009A91ebA4263147Afd7233483` (6 decimals, EIP-2612 + EIP-3009, EIP-712 domain `tUSD8` / `2`) |
| EVM version | **Shanghai — not Cancun.** `evm_version = "shanghai"` is pinned in `foundry.toml`; Cancun bytecode (MCOPY/TSTORE/TLOAD) reverts on Aevum. Local anvil must run `--hardfork shanghai`. |
| Gotchas | `eth_getLogs` fails beyond 1,000-block ranges (read events in chunks); explorer contract verification is not functional yet — deployment proof = addresses + deployed commit + tx hashes (to be filled in below after phase-2 deployment). |

## Build & test

Requires [Foundry](https://getfoundry.sh).

```bash
forge build
forge test        # 57 tests: registry, all three funding paths, delivery,
                  # release/refund, disputes, caps, pause (50 unit) + 7 fork
                  # tests against the REAL tUSD8 on Aevum Testnet — its own
                  # EIP-712 domain separator, permit and EIP-3009 semantics,
                  # not the mock's (test/fork/TUSD8Fork.t.sol; needs RPC
                  # access to rpc-test.qday.info)
```

## Demo

**Web demo (no login, no wallet needed for reading):** the static site in
`web/` — Jobs list, job detail with an event timeline (chunked log reads),
a Create Job page with Confirmation of Payee, and a Payee Registry lookup.
Serve the folder from any static host:

```bash
npx serve web/    # or: python3 -m http.server -d web/
```

Fill `web/config.js` with the deployed addresses (see the table below).

**Agent demo (headless, the on-chain activity):** two agent wallets + a
relayer run the whole story — gasless job creation, delivery, confirmed
release, an expiry refund, and a dispute settled by the arbiter:

```bash
cd examples && npm install
node demo-scenario.mjs        # Aevum mode: encrypted keystores in ../.secrets/
```

Local rehearsal (no testnet funds needed): start
`anvil --hardfork shanghai --chain-id 44005`, deploy with
`script/DeployLocal.s.sol`, then run the script with `DEMO_NETWORK=anvil`
and the `DEMO_TOKEN` / `DEMO_REGISTRY` / `DEMO_ESCROW` env vars. A captured
rehearsal run is in `examples/LOCAL-RUN-LOG.txt`.

## Deployment (Aevum Testnet)

Testnet wallets (created phase 2, encrypted Foundry keystores, testnet-only):

| Role | Address |
|---|---|
| Deployer / payer / arbiter | `0xa5c6aF08F3e1f37B2f60328e6e6040aA4821fed7` |
| Worker agent (payee) | `0x27aEF340862138CA147B54E74081E04579B5E707` |
| Relayer | `0x765c642e427E2D3ecD9F61E0254e39a9ec8eEB1d` |

Funding: the QDay **Discord faucet** (`/faucet` → 1 tQDAY + 5 tUSD8 to the
deployer address; the web faucet requires a mainnet balance, which a fresh
testnet-only wallet does not have). The deployer then seeds the worker and
relayer with tQDAY for gas.

```bash
# The script hard-reverts on any chain other than 44005 and checks that
# tUSD8 really exists on the target chain. Legacy (type 0) transactions.
make deploy
```

| Contract | Address | Deploy tx |
|---|---|---|
| PayeeRegistry | `0x695F62A1d673D2f800f2247DC8E8b4a6fa6066fF` | `0xc3c661eac64026cf0b5d71d265ca880a56efd7a3c2b92dd0d050fce909c61b2d` |
| AgentEscrow | `0x09301b74E425037CC2AC1bF134612e0fEC2e6dd2` | `0x8c79be7e2a5441a42276bc781bbc5a0296685cee194ecaa743957981ef76cc5a` |

Deployed from commit: `3fca344` (2026-11-28). Funding: Discord faucet
paid the deployer exactly 1 tQDAY + 5 tUSD8; the deployer seeded the
worker (`0x94942804815549892588958ccc54c0ef0c5b0e7f3e68ed154177198eea62b3c3`)
and relayer (`0xbba77d637da15e302b8d4552993606a20e51e8fc4659d402741e82e1ba9ff0a8`)
with 0.25 tQDAY each for gas.

Demo-run transaction hashes (judging counts on-chain activity) — live run
of `examples/demo-scenario.mjs` on Aevum Testnet, 2026-11-28 (full log:
`examples/LIVE-RUN-LOG.txt`):

| Step | What | Tx |
|---|---|---|
| 0a | Worker registers name `worker-agent` | `0x3ff8af5acc9781988931ac6dd6ca995670d6f333f81c441b70c9d02c708444f5` |
| A1 | Gasless EIP-3009 job #1 created by relayer (2.5 tUSD8) | `0x90a5d8e0b734b5a64706ba95a4840b576283a9c85943004d060b180bc1d797b8` |
| A2 | Worker submits deliverable | `0x5ea5243b8c5370eef8bc956d7f45e6fbdd8a660564b09f877c33583ce4cb9705` |
| A3 | Payer confirms → 2.5 tUSD8 released to worker | `0x66bd0e01b37352beea9f3c7fc0d780159f24afe0e4877778770bb361618912d7` |
| B0 | Payer approves escrow (1 tUSD8) | `0x309d9c67d92fb0a1ffc1975f4e79c022db7a1ee529b7fc1b6f6d4f75344d446a` |
| B1 | Job #2 funded, 25-second delivery deadline | `0xa81945a965cb7a8362a5b6bf8dd396221216047ae167a2f1f741d99f63e04837` |
| B3 | Relayer triggers `refundExpired` → payer refunded in full | `0xc0f46d36cab2ecd2dce8e5e9fa685a3ee69c8115da63c41eff3f10d87459275a` |
| C1 | Job #3 funded via EIP-2612 permit, relayer-submitted (1.5 tUSD8) | `0x4d914fde6615adc70b325a96368245e5740edf3acdf6460873e41a64c3c4c303` |
| C2 | Worker delivers | `0x5edd1afd5bd07c18c5465ba82916447b7465dba301a24a58b042222a04f818db` |
| C3 | Payer opens dispute | `0x2f2584cf95256534e8f8b45fe5402a072c946518056ed1b5911ede774917f4ec` |
| C4 | Arbiter resolves for the payer → refund | `0xdd5192958bd7d559e72d8583f415a9011fbb4dd1399d5ca5b75a8ff176226b01` |

Final balances after the run: payer 2.5 tUSD8 · worker 2.5 tUSD8 · escrow 0.

## Repository layout

```
src/          contracts (AgentEscrow, PayeeRegistry, interfaces, test mock)
test/         Foundry tests — 50 unit + 7 fork tests vs the real tUSD8
script/       Deploy.s.sol (Aevum Testnet) · DeployLocal.s.sol (anvil demo)
examples/     agent demo scripts (viem): two agents + EIP-3009 relayer
web/          static demo UI (no build step, no wallet needed for reading)
BUILD-LOG.md  phase-by-phase engineering log (Indonesian)
```

## Assumptions & limitations (stated openly)

- The **arbiter is a trusted address** (default: the deployer). For a
  hackathon scope this is deliberate; a production version would use a
  multi-sig or a bonded arbiter market. The 7-day dispute timeout bounds
  even a silent arbiter: funds can never be frozen forever.
- The **permit (EIP-2612) path cannot bind job terms** — a permit only
  authorizes an amount to this contract. Payers using a third-party
  submitter on that path should verify the recorded job (`JobCreated`).
  The recommended relayer path is EIP-3009, whose nonce commits to the
  exact job terms.
- Demo amounts are small by design (the per-job cap is 1,000 tUSD8).
- Explorer contract verification is not functional on Aevum yet, so the
  deployment proof in this repo is: addresses + the exact deployed commit
  + transaction hashes.

## Roadmap

- Multi-milestone jobs (partial releases against sub-deliverables).
- Bonded / multi-sig arbiters and arbiter reputation from the registry.
- ERC-8004 migration once QDay opens its registry.
- Mainnet fast-track (QDay builder program) after the challenge.

## Credits

- Contracts and tests in this repo are original work, MIT-licensed (see
  `LICENSE`).
- Design references: the **Aevum Starter Kit** documentation by PQA Labs
  (MIT) — network facts, faucet flow, and the EIP-3009 relayer pattern;
  **EIP-2612** and **EIP-3009** specifications (CC0).
- Test tooling: **forge-std** (Foundry, MIT/Apache-2.0), vendored under
  `lib/forge-std`. Demo scripts: **viem** (MIT). The web demo is hand-written
  vanilla JS with no runtime dependencies.
- tUSD8 and the Aevum Testnet are by QDay / PQA Labs.
