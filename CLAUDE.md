# CLAUDE.md

Contract that takes a flash loan from a Uniswap V3 pool and repays it in the same transaction, with the fee paid by the caller. Takes precedence over the parent folder `CLAUDE.md`.

## Scope

Origin: course exercise `Bloque26` (`UniswapV3Flash`), hardened with the shared best practices. No owner and no rescue function, on purpose (see `SECURITY.md`). The borrowed tokens are not used yet. Pending extension: arbitrage between two pools of the same pair with different fee tiers. It starts only after the owner has reviewed the current code and asks for it; details in the local `PLAN.md`.

## Commands

```bash
forge build && forge test                    # 36 tests; the 4 fork tests are skipped without a fork
FOUNDRY_PROFILE=ci forge test                # exhaustive fuzz and invariants
forge test --match-path "test/fork/*" --fork-url https://ethereum-rpc.publicnode.com   # optional fork tests
forge fmt --check
forge coverage --no-match-coverage "script|test" --report summary
forge snapshot --check                       # run `forge snapshot` after intentional gas changes
slither . --exclude-dependencies --config-file slither.config.json --fail-low   # needs a venv
forge script script/LocalDeploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast   # needs anvil
```

`forge` lives in `~/.foundry/bin` and may not be on the PATH.

## Architecture

- `src/UniswapV3Flash.sol`: `flash` validates, sorts tokens with their amounts and calls `pool.flash`; `uniswapV3FlashCallback` authenticates the pool through the factory and repays (`_repay`): borrowed amount from the contract, fee from the initiator. `quoteFee` gives the amount to approve.
- `script/Deploy.s.sol` reads `UNISWAP_V3_FACTORY` and `PRIVATE_KEY` from the environment; `script/LocalDeploy.s.sol` deploys mocks on Anvil.

## Tests

- `test/helpers/Fixture.sol`: shared setup (two sorted tokens, mock factory and pool, funded user).
- `test/unit/`, `test/fuzz/`, `test/invariant/` (handler with ghost variables), `test/fork/` (optional, skipped without a fork). Naming: `test_`, `test_RevertWhen_`, `testFuzz_`, `invariant_`.
- `test/mocks/`: `MockUniswapV3` reproduces the real pool's flash rules (lock, liquidity, fee rounded up, callback on the caller, balance checks); `MockUSDT`, `MockFeeToken` and `MockReentrantToken` model the awkward tokens.
- Tests cover the edge cases of the current code. The owner does not want tests that reproduce past bugs.

## Conventions

- Custom errors, no `require` with strings. `SafeERC20`, `ReentrancyGuard` and Checks-Effects-Interactions.
- Slither silences are inline, with the reason. No global detector exclusion.
- No commit or push without the owner's approval. Push right after each commit. No `Co-Authored-By` lines.
- Never claim an audit. Real keys only in `.env` (ignored). The keys used in `LocalDeploy` are Anvil's public development keys.
- When an issue is fixed or found, update `SECURITY.md` in the same step.
- The mentoring walkthrough of the contract is left for the end of the work.
