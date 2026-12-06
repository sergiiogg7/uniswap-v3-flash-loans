# Uniswap V3 Flash Loans

[![CI](https://github.com/sergiiogg7/uniswap-v3-flash-loans/actions/workflows/test.yml/badge.svg)](https://github.com/sergiiogg7/uniswap-v3-flash-loans/actions/workflows/test.yml) ![Solidity](https://img.shields.io/badge/Solidity-0.8.24-363636) ![Foundry](https://img.shields.io/badge/Foundry-1.7.1-orange) ![Tests](https://img.shields.io/badge/tests-40-brightgreen) ![Coverage](https://img.shields.io/badge/coverage-100%25-brightgreen)

A contract that takes a flash loan from a Uniswap V3 pool and repays it in the same transaction. **The caller pays the pool fee; the contract never needs funds of its own and keeps nothing of a loan.**

> **Status:** educational project based on a course exercise, **not audited** and not meant to hold real funds. The borrowed tokens are not used for anything yet: the project shows the mechanism of a flash loan and how to make its callback safe. Accepted limitations are listed in [`SECURITY.md`](SECURITY.md). Not deployed on a public network.

## What is a flash loan

A loan with no collateral that must be repaid, plus a fee, before the transaction ends. If the repayment is short, the pool reverts and the loan never happened. Uniswap V3 pools lend any of their two tokens through `pool.flash`, and then call the borrower back so that it can use the money and return it.

## Flow

```text
 caller                  UniswapV3Flash                      Pool
   | approve(flash, fee)       |                               |
   |-------------------------->|                               |
   | flash(tokenA, tokenB, ..) |                               |
   |-------------------------->| pool.flash(this, amounts)     |
   |                           |------------------------------>|
   |                           |<------------------------------| sends the borrowed tokens
   |                           |<------------------------------| uniswapV3FlashCallback(fees)
   |                           | returns the borrowed tokens   |
   |                           |------------------------------>|
   |-------------------- fee, moved by the contract ---------->|
   |                           |                               | checks its balances
```

## Usage

```solidity
// Borrow 1,000,000 USDC from the 0.3 % USDC/WETH pool. The fee is 3,000 USDC.
uint256 fee = flasher.quoteFee(1_000_000e6, 3000);
usdc.approve(address(flasher), fee);
flasher.flash(address(usdc), address(weth), 3000, 1_000_000e6, 0);
```

| Function | What it does |
|---|---|
| `flash(tokenA, tokenB, poolFee, amountA, amountB)` | Borrows one or both tokens of the pool `(tokenA, tokenB, poolFee)`. Tokens can be passed in any order: each amount refers to the token in the same position |
| `quoteFee(amount, poolFee)` | The fee to approve: `amount * poolFee / 1e6`, rounded up like the pool does |
| `uniswapV3FlashCallback(fee0, fee1, data)` | Called by the pool. Rejects any caller that is not the pool named in the loan data |

The event `FlashLoanExecuted(initiator, pool, amount0, amount1, fee0, fee1)` reports amounts in the pool's token order (lower address first).

## Protections

- **The callback only accepts the genuine pool**, the one the Uniswap factory registers for the pair and tier. Otherwise anyone could name a victim as the payer and spend the victim's approval.
- **Only the caller of `flash` pays**, and exactly the pool fee.
- **Exact repayment**: the contract returns what it borrowed, never its whole balance, so tokens sitting in it cannot be pulled out by a loan.
- **`SafeERC20`**: works with tokens that return nothing, such as USDT (checked on a mainnet fork against the real token).
- **`ReentrancyGuard`** on `flash`.
- **No owner and no admin functions**, so there is nothing to take over.

## Build and test

```bash
forge build
forge test                                  # unit, fuzz and invariant tests; fork tests are skipped
FOUNDRY_PROFILE=ci forge test               # exhaustive fuzz and invariants
forge coverage --no-match-coverage "script|test" --report summary
forge fmt --check
forge snapshot --check
```

| Suite | Tests | What it proves |
|---|---|---|
| `test/unit` | 29 | Every function, error, event and edge case, against a mock pool that applies the same rules as the real one |
| `test/fuzz` | 4 | The caller pays exactly the rounded-up fee for any amounts and token order; nobody else can call the callback |
| `test/invariant` | 3 | After any sequence of loans and donations the pool gained exactly the fees, the users paid exactly the fees and the contract holds only what was donated |
| `test/fork` | 4 | The same flows against the real Uniswap V3 on Ethereum mainnet, including real USDT. Optional: skipped without a fork |

Line coverage of `src/` is 100 %.

### Fork tests (optional)

```bash
forge test --match-path "test/fork/*" --fork-url https://ethereum-rpc.publicnode.com
```

## Deploy

```bash
cp .env.example .env     # fill RPC_URL, PRIVATE_KEY and UNISWAP_V3_FACTORY
source .env
forge script script/Deploy.s.sol --rpc-url $RPC_URL --broadcast
```

### Local demo on Anvil

```bash
anvil
forge script script/LocalDeploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast
```

It deploys two mock tokens, a mock factory with a funded 0.3 % pool and the flash contract, and gives Anvil's account 1 some WETH to pay fees. With the addresses it prints, and using that account's public development key:

```bash
cast send $WETH "approve(address,uint256)" $FLASH 3000000000000000000 --private-key $USER_KEY
cast send $FLASH "flash(address,address,uint24,uint256,uint256)" $WETH $USDC 3000 1000000000000000000000 0 --private-key $USER_KEY
cast call $WETH "balanceOf(address)(uint256)" $POOL     # 3 WETH more than before
```

## Layout

```text
src/UniswapV3Flash.sol         the contract
script/                        Deploy and LocalDeploy
test/unit|fuzz|invariant|fork  test suites
test/mocks, test/helpers       mock factory, pool and tokens (USDT-like, fee-on-transfer, reentrant), shared fixture
```
