// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IUniswapV3Factory} from "@uniswap/v3-core/contracts/interfaces/IUniswapV3Factory.sol";
import {IUniswapV3Pool} from "@uniswap/v3-core/contracts/interfaces/IUniswapV3Pool.sol";
import {IUniswapV3FlashCallback} from "@uniswap/v3-core/contracts/interfaces/callback/IUniswapV3FlashCallback.sol";
import {ISwapRouter} from "./interfaces/ISwapRouter.sol";

/// @title UniswapV3Arbitrage — arbitrage between two fee tiers, funded by a flash loan
/// @notice Borrows `tokenBorrow`, sells it for `tokenTrade` in one pool, sells that back in another, repays the loan
///         and sends the difference to the caller. If the difference is below `minProfit`, everything reverts.
/// @dev Educational project, not audited. The caller never approves or sends tokens: the only thing at risk is the gas.
///      No owner and no rescue function: tokens sent to the contract cannot be recovered, and no trade ever spends them.
///
/// THREE POOLS OF THE SAME PAIR, EACH WITH ITS OWN FEE TIER:
///   - the LOAN pool (`loanFee`) only lends. It is locked until repaid, so it cannot be traded in
///   - the FIRST pool (`firstFee`) is where `tokenTrade` is cheap: sell `tokenBorrow` there
///   - the SECOND pool (`secondFee`) is where `tokenTrade` is expensive: buy `tokenBorrow` back there
///
/// The price difference has to cover the two swap fees and the loan fee before there is any profit.
contract UniswapV3Arbitrage is IUniswapV3FlashCallback, ReentrancyGuard {
    using SafeERC20 for IERC20;

    /// @notice What the caller asks for
    struct ArbitrageParams {
        address tokenBorrow; // borrowed, repaid and paid out as profit
        address tokenTrade; // held only between the two swaps
        uint24 loanFee; // tier of the pool that lends
        uint24 firstFee; // tier where `tokenBorrow` is sold
        uint24 secondFee; // tier where `tokenBorrow` is bought back
        uint256 amount; // how much `tokenBorrow` to borrow
        uint256 minProfit; // smallest acceptable profit, in `tokenBorrow`
    }

    /// @dev What `arbitrage` hands to the callback through the loan pool
    struct LoanData {
        ArbitrageParams params;
        uint256 balanceBefore; // `tokenBorrow` already in the contract, which must not be spent
    }

    /// @notice The Uniswap V3 factory that decides which pools are genuine
    /// @dev Uppercase on purpose: Foundry's linter wants SCREAMING_SNAKE_CASE for immutables, Slither wants mixedCase
    // slither-disable-next-line naming-convention
    IUniswapV3Factory public immutable FACTORY;

    /// @notice The Uniswap V3 SwapRouter used for both swaps
    // slither-disable-next-line naming-convention
    ISwapRouter public immutable ROUTER;

    /// @notice An address argument was the zero address
    error ZeroAddress();
    /// @notice The amount to borrow was zero
    error ZeroAmount();
    /// @notice `tokenBorrow` and `tokenTrade` are the same token
    error IdenticalTokens();
    /// @notice Both swaps use the same fee tier, which can only lose money
    error IdenticalPools();
    /// @notice A swap uses the lending pool, which is locked during the loan
    error LoanPoolUsedForSwap();
    /// @notice The factory has no pool for this pair and loan tier
    error InvalidPool();
    /// @notice The lending pool has no liquidity in range, so it cannot lend
    error NoLiquidity();
    /// @notice The callback was not called by the pool described in its data
    error UnauthorizedCallback();
    /// @notice The swaps did not return enough to repay the loan and leave `minProfit`
    /// @param returned `tokenBorrow` available after the swaps
    /// @param required Loan, loan fee and `minProfit`
    error InsufficientProfit(uint256 returned, uint256 required);

    /// @notice Emitted after a successful arbitrage
    /// @param initiator The caller, who receives the profit
    /// @param tokenBorrow The token borrowed and earned
    /// @param tokenTrade The token traded in between
    /// @param amount The amount borrowed
    /// @param profit What the initiator received, in `tokenBorrow`
    event ArbitrageExecuted(
        address indexed initiator,
        address indexed tokenBorrow,
        address indexed tokenTrade,
        uint256 amount,
        uint256 profit
    );

    /// @param _factory Address of the Uniswap V3 factory
    /// @param _router Address of the Uniswap V3 SwapRouter
    constructor(address _factory, address _router) {
        if (_factory == address(0) || _router == address(0)) revert ZeroAddress();
        FACTORY = IUniswapV3Factory(_factory);
        ROUTER = ISwapRouter(_router);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // ARBITRAGE
    // ═══════════════════════════════════════════════════════════════════════

    /// @notice Run one arbitrage and receive the profit
    /// @dev Simulate it with `eth_call` first: the return value is the profit it would make right now
    /// @param params The trade, see `ArbitrageParams`
    /// @return profit The `tokenBorrow` sent to the caller
    function arbitrage(ArbitrageParams calldata params) external nonReentrant returns (uint256 profit) {
        address pool = _validate(params);

        IERC20 borrowed = IERC20(params.tokenBorrow);
        IERC20 traded = IERC20(params.tokenTrade);
        uint256 balanceBefore = borrowed.balanceOf(address(this));
        uint256 tradedBefore = traded.balanceOf(address(this));

        // The pool reads `amount0` as its own token0, the lower address
        bool isToken0 = params.tokenBorrow < params.tokenTrade;
        IUniswapV3Pool(pool)
            .flash(
                address(this),
                isToken0 ? params.amount : 0,
                isToken0 ? 0 : params.amount,
                abi.encode(LoanData(params, balanceBefore))
            );

        // The callback guaranteed at least `minProfit` on top of what was already here
        profit = borrowed.balanceOf(address(this)) - balanceBefore;
        // Emitted after the loan because the profit is only known now; `nonReentrant` keeps the order of events
        // slither-disable-next-line reentrancy-events
        emit ArbitrageExecuted(msg.sender, params.tokenBorrow, params.tokenTrade, params.amount, profit);

        if (profit > 0) borrowed.safeTransfer(msg.sender, profit);
        // If the second swap could not use all of `tokenTrade`, the rest is the caller's too
        uint256 tradedLeft = traded.balanceOf(address(this)) - tradedBefore;
        if (tradedLeft > 0) traded.safeTransfer(msg.sender, tradedLeft);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // FLASH LOAN CALLBACK
    // ═══════════════════════════════════════════════════════════════════════

    /// @notice Called by the lending pool after it has sent the loan: trade, check the profit and repay
    /// @dev SECURITY: only the pool the factory registers for the data's pair and loan tier is accepted. A genuine
    ///      pool calls this function only on the contract that called its `flash`, so `data` was written by
    ///      `arbitrage`. Without that check anyone could make this contract trade whatever it holds.
    /// @param fee0 Loan fee owed in token0
    /// @param fee1 Loan fee owed in token1
    /// @param data The `LoanData` encoded by `arbitrage`
    function uniswapV3FlashCallback(uint256 fee0, uint256 fee1, bytes calldata data) external override {
        LoanData memory loan = abi.decode(data, (LoanData));
        ArbitrageParams memory p = loan.params;
        if (msg.sender != FACTORY.getPool(p.tokenBorrow, p.tokenTrade, p.loanFee)) revert UnauthorizedCallback();

        uint256 bought = _swap(p.tokenBorrow, p.tokenTrade, p.firstFee, p.amount);
        _swap(p.tokenTrade, p.tokenBorrow, p.secondFee, bought);

        uint256 owed = p.amount + (p.tokenBorrow < p.tokenTrade ? fee0 : fee1);
        uint256 returned = IERC20(p.tokenBorrow).balanceOf(address(this)) - loan.balanceBefore;
        uint256 required = owed + p.minProfit;
        if (returned < required) revert InsufficientProfit(returned, required);

        IERC20(p.tokenBorrow).safeTransfer(msg.sender, owed);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // INTERNAL HELPERS
    // ═══════════════════════════════════════════════════════════════════════

    /// @dev Checks the request and returns the lending pool
    function _validate(ArbitrageParams calldata p) private view returns (address pool) {
        if (p.tokenBorrow == address(0) || p.tokenTrade == address(0)) revert ZeroAddress();
        if (p.tokenBorrow == p.tokenTrade) revert IdenticalTokens();
        if (p.amount == 0) revert ZeroAmount();
        if (p.firstFee == p.secondFee) revert IdenticalPools();
        if (p.loanFee == p.firstFee || p.loanFee == p.secondFee) revert LoanPoolUsedForSwap();

        pool = FACTORY.getPool(p.tokenBorrow, p.tokenTrade, p.loanFee);
        if (pool == address(0)) revert InvalidPool();
        if (IUniswapV3Pool(pool).liquidity() == 0) revert NoLiquidity();
    }

    /// @dev Swaps in one pool through the router and returns what actually arrived. The legs have no minimum of their
    ///      own: the profit check after both is the protection. `deadline` is the current block for the same reason.
    function _swap(address tokenIn, address tokenOut, uint24 fee, uint256 amountIn) private returns (uint256 received) {
        uint256 outBefore = IERC20(tokenOut).balanceOf(address(this));
        IERC20(tokenIn).forceApprove(address(ROUTER), amountIn);

        // What arrived is measured from the balance instead of trusting the returned number
        // slither-disable-next-line unused-return
        ROUTER.exactInputSingle(
            ISwapRouter.ExactInputSingleParams({
                tokenIn: tokenIn,
                tokenOut: tokenOut,
                fee: fee,
                recipient: address(this),
                deadline: block.timestamp,
                amountIn: amountIn,
                amountOutMinimum: 0,
                sqrtPriceLimitX96: 0
            })
        );

        IERC20(tokenIn).forceApprove(address(ROUTER), 0);
        received = IERC20(tokenOut).balanceOf(address(this)) - outBefore;
    }
}
