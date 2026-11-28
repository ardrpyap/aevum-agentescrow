.PHONY: build test fmt deploy

build:
	forge build

test:
	forge test

fmt:
	forge fmt

# PHASE 2 ONLY — deploys to Aevum Testnet (chain 44005). Requires a funded
# testnet deployer (see .env.example; an encrypted keystore is preferred
# over DEPLOYER_PRIVATE_KEY). Transactions on Aevum are legacy (type 0).
deploy:
	forge script script/Deploy.s.sol:Deploy --rpc-url aevum_testnet --broadcast --legacy
