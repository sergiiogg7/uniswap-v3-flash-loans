// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title ISwapRouter
/// @notice The only function used from Uniswap V3's original `SwapRouter` (its params include `deadline`)
interface ISwapRouter {
    struct ExactInputSingleParams {
        address tokenIn;
        address tokenOut;
        uint24 fee;
        address recipient;
        uint256 deadline;
        uint256 amountIn;
        uint256 amountOutMinimum;
        uint160 sqrtPriceLimitX96;
    }

    /// @notice Swaps `amountIn` of one token for as much as possible of another, in one pool
    /// @param params The swap
    /// @return amountOut The amount of `tokenOut` received
    function exactInputSingle(ExactInputSingleParams calldata params) external payable returns (uint256 amountOut);
}
