# Security

## Status

Educational project based on a course exercise. **It has not been audited** by any external party and is not meant to hold real funds. The review described here was done by the author with tests, mutation checks and Slither. It is not deployed on a public network.

## Measures in place

In `UniswapV3Flash` (the arbitrage has its own section below):

| Measure | Where |
|---|---|
| The callback only accepts the pool the factory registers for the loan's pair and tier | `uniswapV3FlashCallback` (`UnauthorizedCallback`) |
| The payer of the fees is always the caller of `flash` | `flash` writes `msg.sender` into the callback data |
| Exact repayment of the borrowed amount, never the contract's balance | `_repay` |
| `SafeERC20` for every transfer | `_repay` |
| `ReentrancyGuard` (`nonReentrant`) | `flash` |
| Amounts sorted together with their tokens | `flash` |
| Zero addresses, identical tokens and empty loans rejected | `ZeroAddress`, `IdenticalTokens`, `ZeroAmount` |
| Missing pool and pool without liquidity rejected | `InvalidPool`, `NoLiquidity` |
| No owner and no admin function | whole contract |
| Custom errors only, no `require` with strings | whole contract |

## Why the callback is safe

A Uniswap V3 pool calls `uniswapV3FlashCallback` only on the contract that called its `flash`. This contract calls `pool.flash` only from `flash`, which puts `msg.sender` in the data. So when the caller of the callback is a genuine pool, the data was written by `flash` and the payer asked for the loan. A caller that is not the pool named by the data is rejected, and the check asks the factory, never the caller.

Creating Uniswap pools is permissionless, so a genuine pool may hold a malicious token. Such a pool can only be used by someone who calls `flash` on it, who pays with their own funds, and its token cannot re-enter `flash`.

## Arbitrage (`UniswapV3Arbitrage`)

It holds nothing and takes nothing from the caller: no approval is ever needed. The risk to cover is that someone makes it spend what it holds, or that a trade returns less than it should.

| Measure | Where |
|---|---|
| The callback only accepts the pool the factory registers for the loan's pair and tier. Only then is `data` known to come from `arbitrage` | `uniswapV3FlashCallback` (`UnauthorizedCallback`) |
| Profit checked on real balances after both swaps: loan, fee and `minProfit`, or everything reverts | `InsufficientProfit` |
| Tokens already in the contract are excluded from the profit, so they can neither cover a loss nor be paid out | `balanceBefore`, `_swap` measures what arrived |
| Allowance to the router set to the exact input and revoked after each swap | `_swap` |
| Unsold `tokenTrade` after a partial fill goes to the caller | `arbitrage` |
| `ReentrancyGuard`, `SafeERC20` | `arbitrage`, all transfers and approvals |
| Same-tier swaps and swaps in the locked lending pool rejected | `IdenticalPools`, `LoanPoolUsedForSwap` |

**No minimum output per swap and no user deadline, on purpose.** Each swap passes `amountOutMinimum = 0` and the current block as deadline: the only thing that matters is the result of both, and `minProfit` checks it atomically. A sandwich can lower the profit down to `minProfit`, never below, so set it above your gas cost.

## Invariants

Of `UniswapV3Flash`, checked by `test/invariant/UniswapV3FlashInvariant.t.sol` after random sequences of loans by several users, in either token order, mixed with donations to the contract:

1. **The contract holds only what was donated to it.** Loans add nothing and take nothing.
2. **The pool gains exactly the fees** of all the loans.
3. **The users pay exactly the fees**, between them.

Of `UniswapV3Arbitrage`, checked by `test/invariant/UniswapV3ArbitrageInvariant.t.sol` with random prices, partial fills and donations:

1. **The contract holds only what was donated to it.**
2. **The lending pool gains exactly the fees** of the successful arbitrages.
3. **The caller never loses**: it starts with nothing and holds at least the reported profits.
4. **No allowance to the router survives a call.**

The tests were checked against deliberate mutations, and each one makes them fail. Flash: repaying the whole balance, removing the callback check, not sorting the amounts, removing the reentrancy guard, rounding the quoted fee down. Arbitrage: removing the callback check, the profit check or the reentrancy guard, counting the previous balance as profit, not revoking the allowance, keeping the unsold token, charging the wrong side's fee and allowing the lending pool in a swap.

## Issues found and their status

Found by reading the original course code. All fixed unless noted.

| # | Issue | Status |
|---|---|---|
| 1 | Anyone could empty the contract's balance: the callback sent all of it to the pool, and an attacker's own pool would hand it to the attacker as fees | Fixed: exact repayment |
| 2 | Overfunding the contract donated the surplus to the liquidity providers | Fixed: exact repayment, and the contract no longer needs funding |
| 3 | No `SafeERC20`: tokens that return nothing (USDT) made the loan revert | Fixed. Tested with a USDT-like mock and with the real USDT on a mainnet fork |
| 4 | The contract had to be funded in an earlier transaction, with no way to get tokens back | Fixed: the fee is taken from the caller inside the loan |
| 5 | Passing the tokens in the reverse order borrowed the other token | Fixed: amounts are sorted with their tokens |
| 6 | The event reported wrong borrowed amounts | Fixed: real amounts, and the initiator is indexed |
| 7 | No reentrancy guard | Fixed |
| 8 | The callback called the unverified caller before checking it | Fixed: only the factory is queried |
| 9 | Missing validation, and the fee documented as rounded down | Fixed |

## Accepted limitations

- **No rescue function.** Tokens sent directly to the contract cannot be recovered. No loan spends them. This is deliberate: an owner and a rescue function would add an admin attack surface to a contract that otherwise has none.
- **Fee-on-transfer and rebasing tokens are not supported.** With a fee-on-transfer token the contract receives less than it borrowed and the whole transaction reverts.
- **Anyone can call `flash`.** They pay their own fees, so there is nothing to protect.
- **Leave only the approval you need.** The contract can only move your tokens when you call `flash` yourself, but approving exactly `quoteFee` is still the good habit.
- **`quoteFee` assumes the tier is the pool's fee**, which is how Uniswap V3 identifies pools. The protocol fee does not change what the borrower pays.
- **The arbitrage can be front-run.** A profitable transaction in a public mempool can be copied or outbid. The caller loses the gas, not funds.
- **The arbitrage needs a third pool to lend**, of the same pair, with a different tier from the two traded.
- **Only the original `SwapRouter`** (with `deadline` in its params) is supported by the arbitrage, not `SwapRouter02`.

## Static analysis

Slither (`--exclude-dependencies --config-file slither.config.json`) reports 0 findings. A few detectors are silenced inline, each with its reason:

- `arbitrary-send-erc20` on the fee transfer: the payer is not `msg.sender` inside the callback, but it is the caller of `flash` (see "Why the callback is safe").
- `naming-convention` on `FACTORY` and `ROUTER`: Foundry's linter wants SCREAMING_SNAKE_CASE for immutables and Slither wants mixedCase.
- `reentrancy-events` on the arbitrage event: the profit is only known after the loan, and `arbitrage` is `nonReentrant`.
- `unused-return` on the router swap: the amount received is measured from the balance.

## Reporting a vulnerability

Use GitHub's private vulnerability reporting (Security tab, "Report a vulnerability"). Please do not open a public issue for a security problem.
