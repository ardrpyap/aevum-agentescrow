// AgentEscrow Pay — demo configuration.
// Fill REGISTRY_ADDRESS / ESCROW_ADDRESS after the Aevum Testnet deployment
// (phase 2). Everything else is fixed by the challenge: chain 44005 and the
// tUSD8 token QDay already deployed.
window.AGENTESCROW_CONFIG = {
  rpcUrl: "https://rpc-test.qday.info",
  chainId: 44005,
  chainName: "Aevum Testnet",
  explorerUrl: "https://explorer-test.qday.info",
  tusd8Address: "0x456569838f1d43009A91ebA4263147Afd7233483",
  registryAddress: "0x695F62A1d673D2f800f2247DC8E8b4a6fa6066fF", // deployed 2026-11-28
  escrowAddress: "0x09301b74E425037CC2AC1bF134612e0fEC2e6dd2", // deployed 2026-11-28
};
