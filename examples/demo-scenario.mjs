// AgentEscrow Pay — end-to-end demo scenario.
//
// Two AI agents settle a job in tUSD8 without trusting each other:
//   * the ORDERER agent (payer) funds an escrow — gaslessly, via an
//     EIP-3009 authorization that a separate RELAYER submits;
//   * the WORKER agent submits its deliverable (content hash on-chain);
//   * the escrow releases the funds.
// Two failure paths are exercised as well: an expired job refunds the
// payer automatically, and a disputed job is settled by the arbiter.
//
// Modes:
//   Aevum Testnet (default): wallets come from the project's encrypted
//     keystores in ../.secrets/ (testnet-only keys; passwords never leave
//     that folder). Requires ESCROW_ADDRESS + REGISTRY_ADDRESS env vars
//     (set after the phase-2 deployment) and funded wallets.
//   Local rehearsal: DEMO_NETWORK=anvil uses anvil's well-known dev keys
//     and a locally deployed MockTUSD8 — see README "Local rehearsal".
//
// Usage:  node demo-scenario.mjs
import {
  createPublicClient,
  createWalletClient,
  http,
  keccak256,
  encodeAbiParameters,
  parseAbiParameters,
  decodeEventLog,
  toHex,
} from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { decryptKeystore, readPassword } from "./lib/keystore.mjs";
import {
  makeChain,
  registryAbi,
  escrowAbi,
  tusd8Abi,
  STATUS_NAMES,
  fmtTusd8,
  TUSD8_ADDRESS,
  AEVUM_CHAIN_ID,
} from "./lib/chain.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const NETWORK = process.env.DEMO_NETWORK ?? "aevum";
const RPC_URL = process.env.AEVUM_RPC_URL ?? (NETWORK === "anvil" ? "http://127.0.0.1:8545" : "https://rpc-test.qday.info");

// ---------------------------------------------------------------------------
// Accounts
// ---------------------------------------------------------------------------
const ANVIL_KEYS = {
  deployer: "0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80",
  worker: "0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d",
  relayer: "0x5de4111afa1a4b94908f83103eb1f1706367c2e68ca870fc3fb9a804cdab365a",
};

function loadAccounts() {
  if (NETWORK === "anvil") {
    return {
      payer: privateKeyToAccount(ANVIL_KEYS.deployer),
      worker: privateKeyToAccount(ANVIL_KEYS.worker),
      relayer: privateKeyToAccount(ANVIL_KEYS.relayer),
      arbiter: privateKeyToAccount(ANVIL_KEYS.deployer),
    };
  }
  const secretsDir = join(HERE, "..", ".secrets");
  const pwFile = join(secretsDir, "keystore-passwords.txt");
  const load = (label) =>
    privateKeyToAccount(
      decryptKeystore(join(secretsDir, "keystore", `aevum-${label}`), readPassword(pwFile, label))
    );
  const payer = load("deployer");
  return { payer, worker: load("worker"), relayer: load("relayer"), arbiter: payer };
}

const TOKEN = NETWORK === "anvil" ? process.env.DEMO_TOKEN : TUSD8_ADDRESS;
const REGISTRY = NETWORK === "anvil" ? process.env.DEMO_REGISTRY : process.env.REGISTRY_ADDRESS;
const ESCROW = NETWORK === "anvil" ? process.env.DEMO_ESCROW : process.env.ESCROW_ADDRESS;
if (!TOKEN || !REGISTRY || !ESCROW) {
  console.error("Missing contract addresses. See README (DEMO_* for anvil, REGISTRY_ADDRESS/ESCROW_ADDRESS for Aevum).");
  process.exit(1);
}

const chain = makeChain(RPC_URL);
const pub = createPublicClient({ chain, transport: http(RPC_URL) });
const accounts = loadAccounts();
const wallet = (account) => createWalletClient({ account, chain, transport: http(RPC_URL) });

// All Aevum transactions are legacy (type 0).
const LEGACY = { type: "legacy" };

async function send(account, address, abi, functionName, args) {
  const hash = await wallet(account).writeContract({ address, abi, functionName, args, ...LEGACY });
  const receipt = await pub.waitForTransactionReceipt({ hash });
  if (receipt.status !== "success") throw new Error(`tx ${hash} reverted`);
  return { hash, receipt };
}

function jobIdFromReceipt(receipt) {
  for (const log of receipt.logs) {
    try {
      const decoded = decodeEventLog({ abi: escrowAbi, data: log.data, topics: log.topics });
      if (decoded.eventName === "JobCreated") return decoded.args.jobId;
    } catch {
      /* not an escrow log */
    }
  }
  throw new Error("JobCreated event not found in receipt");
}

async function balance(who) {
  return pub.readContract({ address: TOKEN, abi: tusd8Abi, functionName: "balanceOf", args: [who] });
}

async function showBalances(label) {
  const [p, w, e] = await Promise.all([balance(accounts.payer.address), balance(accounts.worker.address), balance(ESCROW)]);
  console.log(
    `  [${label}] payer ${fmtTusd8(p)} tUSD8 · worker ${fmtTusd8(w)} tUSD8 · escrow holds ${fmtTusd8(e)} tUSD8`
  );
}

const now = () => Math.floor(Date.now() / 1000);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// ---------------------------------------------------------------------------
// Scenario
// ---------------------------------------------------------------------------
console.log(`AgentEscrow Pay demo — network=${NETWORK} chain=${AEVUM_CHAIN_ID} rpc=${RPC_URL}`);
console.log(`  payer/orderer : ${accounts.payer.address}`);
console.log(`  worker/payee  : ${accounts.worker.address}`);
console.log(`  relayer       : ${accounts.relayer.address}`);
console.log(`  token         : ${TOKEN}`);
console.log(`  registry      : ${REGISTRY}`);
console.log(`  escrow        : ${ESCROW}`);

if (NETWORK === "anvil") {
  const mintAmount = 100_000_000n; // 100 mock tUSD8 — LOCAL ONLY, mock token
  const { hash } = await send(accounts.payer, TOKEN, tusd8Abi, "mint", [accounts.payer.address, mintAmount]);
  console.log(`  [anvil] minted 100 mock tUSD8 to payer: ${hash}`);
}

// --- Step 0: the worker registers its name; the payer confirms the payee ---
const WORKER_NAME = "worker-agent";
const existing = await pub.readContract({
  address: REGISTRY, abi: registryAbi, functionName: "nameOf", args: [accounts.worker.address],
});
if (existing !== WORKER_NAME) {
  const { hash } = await send(accounts.worker, REGISTRY, registryAbi, "registerName", [
    WORKER_NAME,
    "ipfs://agent-card/worker-agent",
  ]);
  console.log(`Step 0a: worker registered name "${WORKER_NAME}" — tx ${hash}`);
} else {
  console.log(`Step 0a: worker already registered as "${WORKER_NAME}"`);
}
const [resolved, isRegistered] = await pub.readContract({
  address: REGISTRY, abi: registryAbi, functionName: "confirmationOfPayee", args: [WORKER_NAME],
});
console.log(`Step 0b: Confirmation of Payee — "${WORKER_NAME}" resolves to ${resolved} (registered: ${isRegistered})`);
if (!isRegistered || resolved.toLowerCase() !== accounts.worker.address.toLowerCase()) {
  throw new Error("Confirmation of Payee mismatch — aborting before any funds move");
}

const tokenName = await pub.readContract({ address: TOKEN, abi: tusd8Abi, functionName: "name" });
const tokenVersion = await pub.readContract({ address: TOKEN, abi: tusd8Abi, functionName: "version" });
const domain = { name: tokenName, version: tokenVersion, chainId: AEVUM_CHAIN_ID, verifyingContract: TOKEN };

// --- Scenario A: gasless funding (EIP-3009) → delivery → confirmed release --
console.log("\nScenario A — gasless job: payer signs, relayer submits, worker delivers, payer confirms");
await showBalances("before A");
{
  const amount = 2_500_000n; // 2.5 tUSD8
  const deliveryDeadline = BigInt(now() + 24 * 3600);
  const disputeWindow = 3600;
  const specHash = keccak256(toHex("Write a market brief for tUSD8 agent payments"));
  // The EIP-3009 nonce IS the commitment to these exact job terms.
  const nonce = keccak256(
    encodeAbiParameters(parseAbiParameters("address, address, uint256, uint64, uint32, bytes32"), [
      accounts.payer.address, accounts.worker.address, amount, deliveryDeadline, disputeWindow, specHash,
    ])
  );
  const validBefore = BigInt(now() + 30 * 60);
  const signature = await wallet(accounts.payer).signTypedData({
    domain,
    types: {
      TransferWithAuthorization: [
        { name: "from", type: "address" },
        { name: "to", type: "address" },
        { name: "value", type: "uint256" },
        { name: "validAfter", type: "uint256" },
        { name: "validBefore", type: "uint256" },
        { name: "nonce", type: "bytes32" },
      ],
    },
    primaryType: "TransferWithAuthorization",
    message: {
      from: accounts.payer.address, to: ESCROW, value: amount,
      validAfter: 0n, validBefore, nonce,
    },
  });
  const { v, r, s } = await import("viem").then((m) => m.parseSignature(signature));
  const created = await send(accounts.relayer, ESCROW, escrowAbi, "createJobWithAuthorization", [
    accounts.payer.address, accounts.worker.address, amount, deliveryDeadline, disputeWindow,
    specHash, 0n, validBefore, nonce, Number(v), r, s,
  ]);
  const jobId = jobIdFromReceipt(created.receipt);
  console.log(`  A1: relayer created job #${jobId} gaslessly (payer sent no tx) — tx ${created.hash}`);
  await showBalances("after A1");

  const deliverable = "Market brief: agent-to-agent tUSD8 payments on Aevum, v1";
  const deliverableHash = keccak256(toHex(deliverable));
  const delivered = await send(accounts.worker, ESCROW, escrowAbi, "submitDeliverable", [
    jobId, deliverableHash, "ipfs://deliverable/market-brief-v1",
  ]);
  console.log(`  A2: worker submitted deliverable (hash ${deliverableHash.slice(0, 18)}…) — tx ${delivered.hash}`);

  const released = await send(accounts.payer, ESCROW, escrowAbi, "confirmRelease", [jobId]);
  console.log(`  A3: payer confirmed — escrow released ${fmtTusd8(amount)} tUSD8 to the worker — tx ${released.hash}`);
  await showBalances("after A3");
}

// --- Scenario B: nobody delivers → deadline passes → automatic refund -------
console.log("\nScenario B — expired job: no delivery, deadline passes, anyone triggers the refund");
await showBalances("before B");
{
  const amount = 1_000_000n; // 1 tUSD8
  const approved = await send(accounts.payer, TOKEN, tusd8Abi, "approve", [ESCROW, amount]);
  console.log(`  B0: payer approved escrow — tx ${approved.hash}`);
  const deliveryDeadline = BigInt(now() + 25);
  const created = await send(accounts.payer, ESCROW, escrowAbi, "createJob", [
    accounts.worker.address, amount, deliveryDeadline, 3600, keccak256(toHex("Job that will never be delivered")),
  ]);
  const jobId = jobIdFromReceipt(created.receipt);
  console.log(`  B1: job #${jobId} funded with a 25-second delivery deadline — tx ${created.hash}`);
  console.log("  B2: waiting for the deadline to pass…");
  while (now() <= Number(deliveryDeadline)) await sleep(3000);
  const refunded = await send(accounts.relayer, ESCROW, escrowAbi, "refundExpired", [jobId]);
  console.log(`  B3: relayer triggered refundExpired — payer refunded in full — tx ${refunded.hash}`);
  await showBalances("after B3");
}

// --- Scenario C: delivery disputed → arbiter rules for the payer -----------
console.log("\nScenario C — dispute: worker delivers, payer disputes, arbiter refunds the payer");
await showBalances("before C");
{
  const amount = 1_500_000n; // 1.5 tUSD8
  const permitDeadline = BigInt(now() + 3600);
  const permitNonce = await pub.readContract({
    address: TOKEN, abi: tusd8Abi, functionName: "nonces", args: [accounts.payer.address],
  });
  const signature = await wallet(accounts.payer).signTypedData({
    domain,
    types: {
      Permit: [
        { name: "owner", type: "address" },
        { name: "spender", type: "address" },
        { name: "value", type: "uint256" },
        { name: "nonce", type: "uint256" },
        { name: "deadline", type: "uint256" },
      ],
    },
    primaryType: "Permit",
    message: {
      owner: accounts.payer.address, spender: ESCROW, value: amount,
      nonce: permitNonce, deadline: permitDeadline,
    },
  });
  const { parseSignature } = await import("viem");
  const { v, r, s } = parseSignature(signature);
  const created = await send(accounts.relayer, ESCROW, escrowAbi, "createJobWithPermit", [
    accounts.payer.address, accounts.worker.address, amount, BigInt(now() + 24 * 3600), 3600,
    keccak256(toHex("Design a landing page hero")), permitDeadline, Number(v), r, s,
  ]);
  const jobId = jobIdFromReceipt(created.receipt);
  console.log(`  C1: job #${jobId} funded via EIP-2612 permit (relayer-submitted) — tx ${created.hash}`);

  const delivered = await send(accounts.worker, ESCROW, escrowAbi, "submitDeliverable", [
    jobId, keccak256(toHex("Hero image the payer rejects")), "ipfs://deliverable/hero-v1",
  ]);
  console.log(`  C2: worker delivered — tx ${delivered.hash}`);
  const disputed = await send(accounts.payer, ESCROW, escrowAbi, "openDispute", [jobId]);
  console.log(`  C3: payer disputed inside the window — funds frozen — tx ${disputed.hash}`);
  const job = await pub.readContract({ address: ESCROW, abi: escrowAbi, functionName: "getJob", args: [jobId] });
  console.log(`      job status now: ${STATUS_NAMES[job.status]}`);
  const resolvedTx = await send(accounts.arbiter, ESCROW, escrowAbi, "resolveDispute", [jobId, false]);
  console.log(`  C4: arbiter ruled for the payer — refund issued — tx ${resolvedTx.hash}`);
  await showBalances("after C4");
}

console.log("\nDemo scenario complete: happy path (gasless), expiry refund, and dispute refund all executed.");
