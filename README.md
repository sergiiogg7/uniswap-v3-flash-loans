# Uniswap V3 Flash Loans

[![CI](https://github.com/sergiiogg7/uniswap-v3-flash-loans/actions/workflows/test.yml/badge.svg)](https://github.com/sergiiogg7/uniswap-v3-flash-loans/actions/workflows/test.yml) ![Solidity](https://img.shields.io/badge/Solidity-0.8.24-363636) ![Foundry](https://img.shields.io/badge/Foundry-1.7.1-orange) ![Tests](https://img.shields.io/badge/tests-74-brightgreen) ![Coverage](https://img.shields.io/badge/coverage-100%25-brightgreen)

Two contracts around Uniswap V3 flash loans:

- **`UniswapV3Flash`**: borrows from a pool and repays in the same transaction. The caller pays the pool fee.
- **`UniswapV3Arbitrage`**: borrows, trades between two other pools of the pair and keeps the price difference.

Neither needs funds of its own, and neither keeps anything of an operation.

> **Status:** educational project based on a course exercise, **not audited** and not meant to hold real funds. `UniswapV3Flash` shows the bare mechanism and how to make its callback safe; `UniswapV3Arbitrage` is a use of it. Accepted limitations are listed in [`SECURITY.md`](SECURITY.md). Not deployed on a public network.

## What is a flash loan

A loan with no collateral that must be repaid, plus a fee, before the transaction ends. If the repayment is short, the pool reverts and the loan never happened. Uniswap V3 pools lend any of their two tokens through `pool.flash`, and then call the borrower back so that it can use the money and return it.

## Flow of `UniswapV3Flash`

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

## Usage of `UniswapV3Flash`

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

## Arbitrage between two fee tiers

`UniswapV3Arbitrage` puts a flash loan to work. The same pair has one pool per fee tier, and their prices can drift apart.

```text
 1. borrow 20,000 USDC from the 0.3 % pool            (loanFee)
 2. buy WETH where it is cheap, the 1 % pool          (firstFee)
 3. sell that WETH where it is expensive, 0.05 %      (secondFee)
 4. repay 20,000 USDC + 60 USDC of loan fee
 5. send what is left to the caller, or revert everything if it is below minProfit
```

**Three pools, not two.** The lending pool is locked until it is repaid, so it cannot be traded in: the arbitrage is between two other pools of the pair.

The caller approves nothing and sends nothing. If the trade does not pay, it reverts and only the gas is lost.

```solidity
UniswapV3Arbitrage.ArbitrageParams memory params = UniswapV3Arbitrage.ArbitrageParams({
    tokenBorrow: USDC, tokenTrade: WETH,
    loanFee: 3000, firstFee: 10_000, secondFee: 500,
    amount: 20_000e6, minProfit: 50e6
});
uint256 profit = arbitrage.arbitrage(params);
```

Simulate it with `eth_call` first: the returned value is the profit it would make now. The price gap has to cover both swap fees and the loan fee. On a mainnet fork, after a 20 WETH sale unbalances the 1 % pool, this trade earns about 990 USDC; without a gap it reverts with `InsufficientProfit`.

> On a public network arbitrage is a race: searchers watch the mempool and copy or outbid profitable transactions. Real bots send them through private relays. This contract shows the on-chain mechanism, not a competitive bot.

## Protections

- **The callbacks only accept the genuine pool**, the one the Uniswap factory registers for the pair and tier. Otherwise anyone could spend a victim's approval, or make the arbitrage contract trade whatever it holds.
- **Only the caller of `flash` pays**, and exactly the pool fee.
- **The arbitrage never takes from the caller**: it pays out at least `minProfit` or reverts. It leaves no allowance to the router.
- **Exact repayment**: the contract returns what it borrowed, never its whole balance, so tokens sitting in it cannot be pulled out by a loan.
- **`SafeERC20`**: works with tokens that return nothing, such as USDT (checked on a mainnet fork against the real token).
- **`ReentrancyGuard`** on `flash` and `arbitrage`.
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
| `test/unit` | 55 | Every function, error, event and edge case, against a mock pool and router that apply the same rules as the real ones |
| `test/fuzz` | 6 | For any amounts and prices: the flash costs exactly the rounded-up fee, and the arbitrage pays the exact profit or reverts |
| `test/invariant` | 7 | After any sequence of operations and donations the lending pool gained exactly the fees, the contracts hold only what was donated and no arbitrage caller lost anything |
| `test/fork` | 6 | The same flows against the real Uniswap V3 on Ethereum mainnet, including real USDT and a real price gap. Optional: skipped without a fork |

Line coverage of `src/` is 100 %.

### Fork tests (optional)

```bash
forge test --match-path "test/fork/*" --fork-url https://ethereum-rpc.publicnode.com
```

## Deploy

```bash
cp .env.example .env     # fill RPC_URL, PRIVATE_KEY, UNISWAP_V3_FACTORY and SWAP_ROUTER
source .env
forge script script/Deploy.s.sol --rpc-url $RPC_URL --broadcast
```

### Local demo on Anvil

```bash
anvil
forge script script/LocalDeploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast
```

It deploys two mock tokens, three pools, a mock router where two of them disagree on the price and both contracts, and gives Anvil's account 1 some WETH to pay flash fees. With the addresses it prints, and using that account's public development key:

```bash
cast send $WETH "approve(address,uint256)" $FLASH 3000000000000000000 --private-key $USER_KEY
cast send $FLASH "flash(address,address,uint24,uint256,uint256)" $WETH $USDC 3000 1000000000000000000000 0 --private-key $USER_KEY
cast call $WETH "balanceOf(address)(uint256)" $POOL     # 3 WETH more than before

# Arbitrage: borrow 1000 WETH, receive 97 WETH of profit
cast send $ARB "arbitrage((address,address,uint24,uint24,uint24,uint256,uint256))" "($WETH,$USDC,3000,500,10000,1000000000000000000000,1)" --private-key $USER_KEY
```

## Layout

```text
src/UniswapV3Flash.sol         flash loan
src/UniswapV3Arbitrage.sol     arbitrage funded by a flash loan
src/interfaces/                the one router function used
script/                        Deploy and LocalDeploy
test/unit|fuzz|invariant|fork  test suites
test/mocks, test/helpers       mock factory, pool, router and tokens (USDT-like, fee-on-transfer, reentrant), shared fixtures
```
