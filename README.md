# PIZZA FARM v0.1

Ethereum mainnet, chain ID 1. Independent, permissionless staking contract for existing Pizza Slices. No owner, proxy, minting, or admin withdrawals.

## Mechanics
- Weight = (sliceLevel + 1) * (crustLevel + 1), range 1–81. Weight is recorded at stake time; unstake, upgrade, restake to update it.
- Approximately 1% of remaining unallocated reserve emitted per 24 hours, exponential per-second decay, not 1% of initial deposit. Integer rounding leaves tiny dust and can slightly affect the result at very small balances. No emissions while no NFTs are staked.
- `fundRewards(amount)` after ERC20 approval is the preferred funding method. Anyone can fund. Direct ERC20 transfers start earning only when a subsequent updating transaction or `syncRewards()` recognizes them; ERC20 transfers do not notify recipients.
- Claim independently of NFT withdrawal. No lockup. Batch stake and unstake. Approve the farm on the existing NFT contract first. Do not transfer NFTs directly to the farm: non-safe direct transfers can permanently trap NFTs without a recorded position. Safe direct transfers are rejected because the farm does not implement ERC721Receiver.
- No keeper required: accounting is lazy, based on timestamps. `pendingRewards` estimates accrued rewards from already recognized funding.
- Assumes standard, non-rebasing PIZZA transfers; fee-on-transfer tokens are not supported. No administrator or rescue function. Unallocated reward funds cannot be withdrawn by funders. Index rounding may leave small unclaimable token dust. Arithmetic uses bounded raw balances; lifetime cumulative index is subject to uint256 limits (far beyond expected supply).

## Local build (Foundry)
Run from this directory in a terminal with Foundry installed:

```sh
forge build
forge test -vvv
```

The tests are dependency-free and use mocks, not mainnet contracts. This package was authored but not compiled or executed in the generation environment because Forge/solc were unavailable and network access to the compiler registry failed. Treat this as unaudited draft code, not production-ready.

## Verify live contracts BEFORE deploying
Use your Ethereum RPC URL in `ETH_RPC_URL`. Commands below use Bash (Git Bash/WSL on Windows).

```sh
PIZZA=0x831A3962e31037cf4Eb8847cb7eA05aaC1Db35B6
SLICES=0xa10fc874aa417f898CebcBFf3Fa548A6e14a083E
CRUST=0x1ccdbe4ce02fa837923fd6956abfe0278826e1e6
cast chain-id --rpc-url "$ETH_RPC_URL"
cast code "$PIZZA" --rpc-url "$ETH_RPC_URL"
cast code "$SLICES" --rpc-url "$ETH_RPC_URL"
cast code "$CRUST" --rpc-url "$ETH_RPC_URL"
cast call "$CRUST" 'pizza()(address)' --rpc-url "$ETH_RPC_URL"
cast call "$CRUST" 'pizzaSlices()(address)' --rpc-url "$ETH_RPC_URL"
cast call "$SLICES" 'sliceLevel(uint256)(uint8)' 1 --rpc-url "$ETH_RPC_URL"
cast call "$CRUST" 'crustLevel(uint256)(uint8)' 1 --rpc-url "$ETH_RPC_URL"
cast call "$PIZZA" 'decimals()(uint8)' --rpc-url "$ETH_RPC_URL"
```

Require chain ID 1, nonempty bytecode, matching Crust Oven token/NFT addresses, expected getter results and 18 token decimals. Confirm the verified deployed bytecode/source and token transfer behavior independently. Test against a mainnet fork and obtain a security review before broadcast.

## Deployment command (only after verification and tests)
Use an encrypted Foundry keystore, not a private key pasted into chat or a shell command:

```sh
cast wallet import pizza-deployer --interactive
forge create src/PizzaFarm.sol:PizzaFarm --rpc-url "$ETH_RPC_URL" --account pizza-deployer --constructor-args "$PIZZA" "$SLICES" "$CRUST"
```

The above is a dry run on current Foundry versions. Add `--broadcast` only after reviewing the transaction and completing security checks. Save the new deployed address and verify its source on Etherscan. No mainnet deployment has been performed.

## Frontend ABI surface
- `stake(uint256)`, `stakeBatch(uint256[])`
- `unstake(uint256)`, `unstakeBatch(uint256[])`
- `claimRewards()`, `pendingRewards(address)`
- `fundRewards(uint256)`, `syncRewards()`
- `getWeight(uint256)`, `totalStakedWeight()`, `positions(uint256)`, `accounts(address)`
- `reserve()`, `accountedBalance()`, `lastUpdate()`

For the UI, note `reserve()` is stored as of the last checkpoint; pending rewards use live timestamps. `accounts` includes settled credit, not all current pending rewards. Enumerate owned/staked token IDs off-chain with NFT ownership and farm events.
