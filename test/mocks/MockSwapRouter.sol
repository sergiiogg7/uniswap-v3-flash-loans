// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ISwapRouter} from "../../src/interfaces/ISwapRouter.sol";
import {MockUniswapV3Factory, MockUniswapV3Pool} from "./MockUniswapV3.sol";

/// @notice Stands in for the `SwapRouter` with a price per pool, so that two tiers can disagree. Like the real one it
///         needs an existing pool that is not locked by a flash loan, and applies the deadline. It pays from its own
///         inventory. `fillBps` makes a pool consume only part of the input, as when it runs out of liquidity.
contract MockSwapRouter is ISwapRouter {
    using SafeERC20 for IERC20;

    MockUniswapV3Factory public immutable factory;

    /// @dev Output per unit of input, scaled by 1e18, by input token and fee tier
    mapping(address tokenIn => mapping(uint24 fee => uint256 rate)) public rate;
    /// @dev Part of the input consumed, in basis points. Zero means all of it
    mapping(uint24 fee => uint256 bps) public fillBps;

    constructor(MockUniswapV3Factory factory_) {
        factory = factory_;
    }

    function setRate(address tokenIn, uint24 fee, uint256 rate_) external {
        rate[tokenIn][fee] = rate_;
    }

    function setFillBps(uint24 fee, uint256 bps) external {
        fillBps[fee] = bps;
    }

    function exactInputSingle(ExactInputSingleParams calldata p) external payable returns (uint256 amountOut) {
        // Same rule as the real router
        require(p.deadline >= block.timestamp, "Transaction too old"); // forge-lint: disable-line(block-timestamp)
        address pool = factory.getPool(p.tokenIn, p.tokenOut, p.fee);
        require(pool != address(0), "no pool");
        require(!MockUniswapV3Pool(pool).locked(), "LOK");
        require(p.amountIn > 0, "AS");

        uint256 bps = fillBps[p.fee];
        uint256 used = bps == 0 ? p.amountIn : p.amountIn * bps / 10_000;
        amountOut = used * rate[p.tokenIn][p.fee] / 1e18;
        require(amountOut >= p.amountOutMinimum, "Too little received");

        IERC20(p.tokenIn).safeTransferFrom(msg.sender, address(this), used);
        IERC20(p.tokenOut).safeTransfer(p.recipient, amountOut);
    }
}
