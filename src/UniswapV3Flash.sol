// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IUniswapV3Factory} from "@uniswap/v3-core/contracts/interfaces/IUniswapV3Factory.sol";
import {IUniswapV3Pool} from "@uniswap/v3-core/contracts/interfaces/IUniswapV3Pool.sol";
import {IUniswapV3FlashCallback} from "@uniswap/v3-core/contracts/interfaces/callback/IUniswapV3FlashCallback.sol";

/// @title UniswapV3Flash — Flash Loan Example
/// @author Blockchain Accelerator - Jose Cruz
/// @notice Borrows from a Uniswap V3 pool and repays inside the same transaction. The caller pays the pool fee.
/// @dev Educational project, not audited. The borrowed tokens are not used for anything: they are returned in the
///      callback. The contract never needs funds of its own and keeps nothing of a loan. It has no owner and no rescue
///      function: tokens sent to it directly cannot be recovered, and no loan ever spends them.
///
/// ══════════════════════════════════════════════════════════════════════════════
/// HOW UNISWAP V3 FLASH LOANS WORK
/// ══════════════════════════════════════════════════════════════════════════════
///
/// A flash loan lets you borrow tokens from a pool, use them and repay them plus a fee, all in ONE transaction.
/// If you don't repay, the entire transaction reverts as if it never happened.
///
/// The flow here is:
///   1. The caller approves this contract for the fee and calls `flash`
///   2. This contract calls `pool.flash(recipient, amount0, amount1, data)`
///   3. The pool transfers the borrowed tokens to this contract
///   4. The pool calls `uniswapV3FlashCallback(fee0, fee1, data)` on this contract
///   5. This contract returns the borrowed amounts and moves the fees from the caller to the pool
///   6. The pool checks its balances: if anything is missing, everything reverts
///
/// FEE CALCULATION:
///   fee = borrowedAmount * poolFee / 1_000_000, ROUNDED UP
///   Example: borrow 1000 USDC from a 0.3% pool → fee = 3 USDC. Borrowing 1 wei costs 1 wei.
contract UniswapV3Flash is IUniswapV3FlashCallback, ReentrancyGuard {
    using SafeERC20 for IERC20;

    /// @dev Pool fees are expressed in hundredths of a basis point: 3000 / 1_000_000 = 0.3 %
    uint256 private constant FEE_DENOMINATOR = 1_000_000;

    /// @dev What `flash` hands to the callback through the pool
    struct FlashData {
        address initiator; // who called `flash` and pays the fees
        address token0; // pool tokens, sorted
        address token1;
        uint24 poolFee;
        uint256 amount0; // borrowed amounts
        uint256 amount1;
    }

    /// @notice The Uniswap V3 factory that decides which pools are genuine
    /// @dev Uppercase on purpose: Foundry's linter wants SCREAMING_SNAKE_CASE for immutables, Slither wants mixedCase
    // slither-disable-next-line naming-convention
    IUniswapV3Factory public immutable FACTORY;

    /// @notice An address argument was the zero address
    error ZeroAddress();
    /// @notice Both amounts to borrow were zero
    error ZeroAmount();
    /// @notice The two tokens are the same token
    error IdenticalTokens();
    /// @notice The factory has no pool for this pair and fee tier
    error InvalidPool();
    /// @notice The pool has no liquidity in range, so it cannot lend
    error NoLiquidity();
    /// @notice The callback was not called by the pool described in its data
    error UnauthorizedCallback();

    /// @notice Emitted when a flash loan is repaid
    /// @param initiator The caller of `flash`, who paid the fees
    /// @param pool The pool that lent the tokens
    /// @param amount0 Borrowed amount of the pool's token0
    /// @param amount1 Borrowed amount of the pool's token1
    /// @param fee0 Fee paid in token0
    /// @param fee1 Fee paid in token1
    event FlashLoanExecuted(
        address indexed initiator, address indexed pool, uint256 amount0, uint256 amount1, uint256 fee0, uint256 fee1
    );

    /// @param _factory Address of the Uniswap V3 factory
    constructor(address _factory) {
        if (_factory == address(0)) revert ZeroAddress();
        FACTORY = IUniswapV3Factory(_factory);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // INITIATE FLASH LOAN
    // ═══════════════════════════════════════════════════════════════════════

    /// @notice Borrow from the pool of `tokenA`/`tokenB` and repay in the same transaction
    /// @dev The caller must have approved this contract for `quoteFee` of every borrowed token. The tokens can be
    ///      passed in any order: each amount always refers to the token in the same position.
    /// @param tokenA One token of the pool
    /// @param tokenB The other token of the pool
    /// @param poolFee Fee tier that identifies the pool (500, 3000, 10000, ...)
    /// @param amountA Amount of `tokenA` to borrow (0 if not borrowing it)
    /// @param amountB Amount of `tokenB` to borrow (0 if not borrowing it)
    function flash(address tokenA, address tokenB, uint24 poolFee, uint256 amountA, uint256 amountB)
        external
        nonReentrant
    {
        if (tokenA == address(0) || tokenB == address(0)) revert ZeroAddress();
        if (tokenA == tokenB) revert IdenticalTokens();
        if (amountA == 0 && amountB == 0) revert ZeroAmount();

        // The pool reads `amount0` as its own token0 (the lower address), so sort the amounts with their tokens
        if (tokenA > tokenB) {
            (tokenA, tokenB) = (tokenB, tokenA);
            (amountA, amountB) = (amountB, amountA);
        }

        address pool = FACTORY.getPool(tokenA, tokenB, poolFee);
        if (pool == address(0)) revert InvalidPool();
        if (IUniswapV3Pool(pool).liquidity() == 0) revert NoLiquidity();

        bytes memory data = abi.encode(FlashData(msg.sender, tokenA, tokenB, poolFee, amountA, amountB));

        IUniswapV3Pool(pool).flash(address(this), amountA, amountB, data);
    }

    /// @notice The fee a pool of tier `poolFee` charges for lending `amount`, rounded up like the pool does
    /// @param amount Amount to borrow
    /// @param poolFee Fee tier of the pool
    /// @return The fee to approve to this contract before calling `flash`
    function quoteFee(uint256 amount, uint24 poolFee) public pure returns (uint256) {
        return Math.mulDiv(amount, poolFee, FEE_DENOMINATOR, Math.Rounding.Ceil);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // FLASH LOAN CALLBACK
    // ═══════════════════════════════════════════════════════════════════════

    /// @notice Called by the pool after it has sent the borrowed tokens to this contract
    /// @dev SECURITY: only the pool that the factory registers for the data's tokens and tier is accepted. A genuine
    ///      pool calls this function only on the contract that called its `flash`, so `data` was written by `flash`
    ///      above and `initiator` really did ask for this loan. Without that check anyone could name a victim as
    ///      initiator and spend the victim's approval.
    /// @param fee0 Fee owed to the pool in token0
    /// @param fee1 Fee owed to the pool in token1
    /// @param data The `FlashData` encoded by `flash`
    function uniswapV3FlashCallback(uint256 fee0, uint256 fee1, bytes calldata data) external override {
        FlashData memory loan = abi.decode(data, (FlashData));
        if (msg.sender != FACTORY.getPool(loan.token0, loan.token1, loan.poolFee)) revert UnauthorizedCallback();

        emit FlashLoanExecuted(loan.initiator, msg.sender, loan.amount0, loan.amount1, fee0, fee1);

        // ── FLASH LOAN LOGIC GOES HERE ──
        // At this point this contract holds the borrowed tokens. This example only repays them.

        _repay(loan.token0, loan.initiator, loan.amount0, fee0);
        _repay(loan.token1, loan.initiator, loan.amount1, fee1);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // INTERNAL HELPERS
    // ═══════════════════════════════════════════════════════════════════════

    /// @dev Returns exactly the borrowed `amount` to the calling pool and moves `fee` from the initiator to it
    function _repay(address token, address initiator, uint256 amount, uint256 fee) private {
        if (amount == 0) return;
        IERC20(token).safeTransfer(msg.sender, amount);
        // `initiator` is not msg.sender here, but it is the caller of `flash` (see the callback's check)
        // slither-disable-next-line arbitrary-send-erc20
        IERC20(token).safeTransferFrom(initiator, msg.sender, fee);
    }
}
