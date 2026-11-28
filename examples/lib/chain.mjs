// Shared chain config + ABIs for the AgentEscrow Pay demo scripts.
import { defineChain, parseAbi } from "viem";

export const AEVUM_CHAIN_ID = 44005;
export const TUSD8_ADDRESS = "0x456569838f1d43009A91ebA4263147Afd7233483";

export function makeChain(rpcUrl) {
  return defineChain({
    id: AEVUM_CHAIN_ID,
    name: "Aevum Testnet",
    nativeCurrency: { name: "tQDAY", symbol: "tQDAY", decimals: 18 },
    rpcUrls: { default: { http: [rpcUrl] } },
    blockExplorers: {
      default: { name: "QDay Explorer", url: "https://explorer-test.qday.info" },
    },
    testnet: true,
  });
}

export const registryAbi = parseAbi([
  "function registerName(string name, string metadataURI)",
  "function releaseName()",
  "function resolve(string name) view returns (address)",
  "function nameOf(address account) view returns (string)",
  "function confirmationOfPayee(string name) view returns (address payee, bool registered)",
  "event NameRegistered(bytes32 indexed nameHash, address indexed owner, string name, string metadataURI)",
]);

export const escrowAbi = parseAbi([
  "function createJob(address payee, uint256 amount, uint64 deliveryDeadline, uint32 disputeWindow, bytes32 specHash) returns (uint256 jobId)",
  "function createJobWithPermit(address payer, address payee, uint256 amount, uint64 deliveryDeadline, uint32 disputeWindow, bytes32 specHash, uint256 permitDeadline, uint8 v, bytes32 r, bytes32 s) returns (uint256 jobId)",
  "function createJobWithAuthorization(address payer, address payee, uint256 amount, uint64 deliveryDeadline, uint32 disputeWindow, bytes32 specHash, uint256 validAfter, uint256 validBefore, bytes32 nonce, uint8 v, bytes32 r, bytes32 s) returns (uint256 jobId)",
  "function submitDeliverable(uint256 jobId, bytes32 deliverableHash, string deliverableURI)",
  "function confirmRelease(uint256 jobId)",
  "function claimAfterDisputeWindow(uint256 jobId)",
  "function refundExpired(uint256 jobId)",
  "function openDispute(uint256 jobId)",
  "function resolveDispute(uint256 jobId, bool releaseToPayee)",
  "function nextJobId() view returns (uint256)",
  "function getJob(uint256 jobId) view returns ((address payer, address payee, uint256 amount, bytes32 specHash, bytes32 deliverableHash, uint64 createdAt, uint64 deliveryDeadline, uint64 deliveredAt, uint64 disputedAt, uint32 disputeWindow, uint8 status) job)",
  "event JobCreated(uint256 indexed jobId, address indexed payer, address indexed payee, uint256 amount, uint64 deliveryDeadline, uint32 disputeWindow, bytes32 specHash, uint8 method)",
  "event DeliverableSubmitted(uint256 indexed jobId, address indexed payee, bytes32 deliverableHash, string deliverableURI)",
  "event JobReleased(uint256 indexed jobId, address indexed payee, uint256 amount, uint8 reason)",
  "event JobRefunded(uint256 indexed jobId, address indexed payer, uint256 amount, uint8 reason)",
  "event DisputeOpened(uint256 indexed jobId, address indexed payer)",
  "event DisputeResolved(uint256 indexed jobId, bool releasedToPayee)",
]);

export const tusd8Abi = parseAbi([
  "function balanceOf(address account) view returns (uint256)",
  "function approve(address spender, uint256 amount) returns (bool)",
  "function transfer(address to, uint256 amount) returns (bool)",
  "function nonces(address owner) view returns (uint256)",
  "function name() view returns (string)",
  "function version() view returns (string)",
  "function decimals() view returns (uint8)",
  "function mint(address to, uint256 amount)",
]);

export const STATUS_NAMES = ["None", "Funded", "Delivered", "Disputed", "Released", "Refunded"];

export function fmtTusd8(raw) {
  const v = BigInt(raw);
  const whole = v / 1_000_000n;
  const frac = (v % 1_000_000n).toString().padStart(6, "0").replace(/0+$/, "");
  return frac ? `${whole}.${frac}` : `${whole}`;
}
