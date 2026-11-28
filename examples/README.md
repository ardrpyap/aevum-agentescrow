# AgentEscrow Pay — agent demo scripts

Headless two-agent demo for AgentEscrow Pay (Aevum Testnet, chain 44005).

`demo-scenario.mjs` runs the full story arc and prints every transaction
hash (judging counts on-chain activity on Aevum):

- **Step 0** — the worker agent registers its name (`worker-agent`) in the
  PayeeRegistry; the payer runs Confirmation of Payee before any funds move.
- **Scenario A (happy path, gasless)** — the payer signs an EIP-3009
  authorization whose nonce commits to the exact job terms; a separate
  **relayer** submits `createJobWithAuthorization` (the payer sends no
  transaction and needs no gas). The worker submits its deliverable
  (content hash on-chain), the payer confirms, the escrow releases 2.5 tUSD8.
- **Scenario B (expiry refund)** — a job with a 25-second delivery deadline
  is never delivered; after the deadline, the relayer triggers
  `refundExpired` and the payer is refunded in full.
- **Scenario C (dispute)** — a job funded via an EIP-2612 permit is
  delivered, disputed by the payer inside the window, and the arbiter
  resolves it with a refund.

## Run on Aevum Testnet

Prerequisites: contracts deployed (see the repo README), the three
testnet wallets funded (deployer receives the Discord faucet drip and
seeds the others with tQDAY), keystores + passwords in `../.secrets/`
(never committed — see `.gitignore`).

```bash
npm install
REGISTRY_ADDRESS=0x... ESCROW_ADDRESS=0x... node demo-scenario.mjs
```

## Rehearse locally (anvil)

```bash
anvil --hardfork shanghai --chain-id 44005
# in the repo root:
DEPLOYER_PRIVATE_KEY=0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80 \
  forge script script/DeployLocal.s.sol:DeployLocal --rpc-url http://127.0.0.1:8545 --broadcast
# then, with the printed addresses:
DEMO_NETWORK=anvil DEMO_TOKEN=0x... DEMO_REGISTRY=0x... DEMO_ESCROW=0x... node demo-scenario.mjs
```

`LOCAL-RUN-LOG.txt` is a captured local rehearsal (anvil, mock token) —
it is rehearsal evidence only; the submission cites the live testnet run.

## Files

- `demo-scenario.mjs` — the scenario runner (narrated, prints tx hashes).
- `lib/chain.mjs` — chain definition (44005), ABIs, formatting helpers.
- `lib/keystore.mjs` — Web3 keystore (v3) decryption so scripts can use
  the encrypted Foundry keystores directly; no plaintext keys anywhere.
