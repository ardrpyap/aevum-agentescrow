// AgentEscrow Pay — tiny dependency-free chain reader.
// Plain JSON-RPC + hand-rolled ABI coding for the handful of calls the demo
// needs, so the site works from any static host with no build step and no
// wallet for reading. (Aevum caps eth_getLogs at 1,000 blocks and has no
// WebSocket RPC, so event reads are chunked and status reads poll.)
const CFG = window.AGENTESCROW_CONFIG;

const SEL = {
  confirmationOfPayee: "0xfb959c17",
  nameOf: "0xf5c57382",
  resolve: "0x461a4478",
  nextJobId: "0xb0c2aa5e",
  getJob: "0xbf22c457",
  createJob: "0x0d7e5f55",
  approve: "0x095ea7b3",
  balanceOf: "0x70a08231",
};

const TOPIC = {
  JobCreated: "0xf284ebaf42040ec07abf97fba70831da8b971804e9a85340d2d6ba7a4f559e36",
  DeliverableSubmitted: "0xd6e08224d8e352ba41a7b2742e81df5f467d734656e33f7bb55b4c3347a1343f",
  JobReleased: "0x007d77446d1b88c56ca87b1f2466264fa0029deb5cff3000f22daa71933c4a93",
  JobRefunded: "0xce5b9a7a7173562dcdebc533d8f42c5ee9e36a64616ef9e4554505aef0262261",
  DisputeOpened: "0x44f3c3ed15c708331582bc379d28659a58f183a563abe41aa4c8889db469f71c",
  DisputeResolved: "0x5a87909bff68caaaaf0b3fd9c74eeccc928832f879315e5c6fb7a73612f26c0c",
};

const STATUS = ["None", "Funded", "Delivered", "Disputed", "Released", "Refunded"];
const RELEASE_REASON = ["Payer confirmed", "Dispute window lapsed", "Arbiter ruled for payee", "Dispute timeout"];
const REFUND_REASON = ["Expired without delivery", "Arbiter ruled for payer"];
const FUNDING_METHOD = ["Approve + transferFrom", "EIP-2612 permit", "EIP-3009 gasless"];

let rpcId = 1;
async function rpc(method, params) {
  const res = await fetch(CFG.rpcUrl, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ jsonrpc: "2.0", id: rpcId++, method, params }),
  });
  const json = await res.json();
  if (json.error) throw new Error(json.error.message ?? "RPC error");
  return json.result;
}

// --- ABI helpers -----------------------------------------------------------
const word = (hex, i) => hex.slice(2 + i * 64, 2 + (i + 1) * 64);
const asUint = (w) => BigInt("0x" + w);
const asAddr = (w) => "0x" + w.slice(24);
const encUint = (v) => BigInt(v).toString(16).padStart(64, "0");
const encAddr = (a) => a.toLowerCase().replace(/^0x/, "").padStart(64, "0");
const encBytes32 = (h) => h.toLowerCase().replace(/^0x/, "").padStart(64, "0");
function encStringArg(s) {
  const bytes = new TextEncoder().encode(s);
  const data = [...bytes].map((b) => b.toString(16).padStart(2, "0")).join("");
  return encUint(32) + encUint(bytes.length) + data.padEnd(Math.ceil(bytes.length / 32) * 64, "0");
}
function decString(hex) {
  const off = Number(asUint(word(hex, 0)));
  const len = Number(asUint(hex.slice(2 + off * 2, 2 + off * 2 + 64)));
  const dataHex = hex.slice(2 + off * 2 + 64, 2 + off * 2 + 64 + len * 2);
  const bytes = new Uint8Array([...dataHex.matchAll(/../g)].map((m) => parseInt(m[0], 16)));
  return new TextDecoder().decode(bytes);
}

async function ethCall(to, data) {
  return rpc("eth_call", [{ to, data }, "latest"]);
}

// --- Contract reads ----------------------------------------------------------
async function confirmationOfPayee(name) {
  const out = await ethCall(CFG.registryAddress, SEL.confirmationOfPayee + encStringArg(name));
  return { payee: asAddr(word(out, 0)), registered: asUint(word(out, 1)) !== 0n };
}
async function nameOf(address) {
  const out = await ethCall(CFG.registryAddress, SEL.nameOf + encAddr(address));
  return decString(out);
}
async function nextJobId() {
  const out = await ethCall(CFG.escrowAddress, SEL.nextJobId);
  return Number(asUint(word(out, 0)));
}
async function getJob(id) {
  const out = await ethCall(CFG.escrowAddress, SEL.getJob + encUint(id));
  return {
    id,
    payer: asAddr(word(out, 0)),
    payee: asAddr(word(out, 1)),
    amount: asUint(word(out, 2)),
    specHash: "0x" + word(out, 3),
    deliverableHash: "0x" + word(out, 4),
    createdAt: Number(asUint(word(out, 5))),
    deliveryDeadline: Number(asUint(word(out, 6))),
    deliveredAt: Number(asUint(word(out, 7))),
    disputedAt: Number(asUint(word(out, 8))),
    disputeWindow: Number(asUint(word(out, 9))),
    status: Number(asUint(word(out, 10))),
  };
}
async function tusd8Balance(address) {
  const out = await ethCall(CFG.tusd8Address, SEL.balanceOf + encAddr(address));
  return asUint(word(out, 0));
}

// eth_getLogs in chunks of at most 1,000 blocks (Aevum limit), newest first,
// until `want` logs are collected or the chain start is reached.
async function getLogsChunked({ address, topics, want = 200, maxChunks = 40 }) {
  const latest = Number(await rpc("eth_blockNumber", []));
  const found = [];
  let to = latest;
  for (let c = 0; c < maxChunks && to >= 0 && found.length < want; c++) {
    const from = Math.max(0, to - 999);
    const logs = await rpc("eth_getLogs", [
      { address, topics, fromBlock: "0x" + from.toString(16), toBlock: "0x" + to.toString(16) },
    ]);
    found.unshift(...logs);
    to = from - 1;
  }
  return found.slice(-want);
}

function decodeJobEvent(log) {
  const t0 = log.topics[0].toLowerCase();
  const jobId = Number(BigInt(log.topics[1]));
  const base = { jobId, blockNumber: Number(log.blockNumber), txHash: log.transactionHash };
  const d = log.data;
  if (t0 === TOPIC.JobCreated) {
    return { ...base, kind: "JobCreated", payer: asAddr(log.topics[2].slice(2)), payee: asAddr(log.topics[3].slice(2)), amount: asUint(word(d, 0)), method: FUNDING_METHOD[Number(asUint(word(d, 4)))] ?? "?" };
  }
  if (t0 === TOPIC.DeliverableSubmitted) {
    const off = Number(asUint(word(d, 1)));
    const len = Number(asUint(d.slice(2 + off * 2, 2 + off * 2 + 64)));
    const uriHex = d.slice(2 + off * 2 + 64, 2 + off * 2 + 64 + len * 2);
    const uri = new TextDecoder().decode(new Uint8Array([...uriHex.matchAll(/../g)].map((m) => parseInt(m[0], 16))));
    return { ...base, kind: "DeliverableSubmitted", deliverableHash: "0x" + word(d, 0), uri };
  }
  if (t0 === TOPIC.JobReleased) return { ...base, kind: "JobReleased", amount: asUint(word(d, 0)), reason: RELEASE_REASON[Number(asUint(word(d, 1)))] ?? "?" };
  if (t0 === TOPIC.JobRefunded) return { ...base, kind: "JobRefunded", amount: asUint(word(d, 0)), reason: REFUND_REASON[Number(asUint(word(d, 1)))] ?? "?" };
  if (t0 === TOPIC.DisputeOpened) return { ...base, kind: "DisputeOpened" };
  if (t0 === TOPIC.DisputeResolved) return { ...base, kind: "DisputeResolved", releasedToPayee: asUint(word(d, 0)) !== 0n };
  return { ...base, kind: "Unknown" };
}

// --- Formatting ---------------------------------------------------------------
function fmtTusd8(raw) {
  const v = BigInt(raw);
  const whole = v / 1_000_000n;
  const frac = (v % 1_000_000n).toString().padStart(6, "0").replace(/0+$/, "");
  return (frac ? `${whole}.${frac}` : `${whole}`) + " tUSD8";
}
const fmtTime = (ts) => (ts ? new Date(ts * 1000).toLocaleString() : "—");
const shortAddr = (a) => (a ? a.slice(0, 6) + "…" + a.slice(-4) : "—");
const explorerTx = (h) => `${CFG.explorerUrl}/tx/${h}`;
const explorerAddr = (a) => `${CFG.explorerUrl}/address/${a}`;

window.AE = {
  CFG, SEL, STATUS, rpc, ethCall, confirmationOfPayee, nameOf, nextJobId, getJob,
  tusd8Balance, getLogsChunked, decodeJobEvent, fmtTusd8, fmtTime, shortAddr,
  explorerTx, explorerAddr, encUint, encAddr, encBytes32,
};
