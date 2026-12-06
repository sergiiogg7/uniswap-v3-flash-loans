// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IUniswapV3FlashCallback} from "@uniswap/v3-core/contracts/interfaces/callback/IUniswapV3FlashCallback.sol";

/// @notice Reproduces the rules of `UniswapV3Pool.flash` that matter to a borrower, for tests and local demos:
///         lock, liquidity required, fee rounded up, callback on the caller and repayment checked by balances
contract MockUniswapV3Pool {
    using SafeERC20 for IERC20;

    address public immutable token0;
    address public immutable token1;
    uint24 public immutable fee;
    uint128 public liquidity = 1e18;
    bool private locked;

    constructor(address token0_, address token1_, uint24 fee_) {
        token0 = token0_;
        token1 = token1_;
        fee = fee_;
    }

    function setLiquidity(uint128 liquidity_) external {
        liquidity = liquidity_;
    }

    function flash(address recipient, uint256 amount0, uint256 amount1, bytes calldata data) external {
        require(!locked, "LOK");
        locked = true;
        require(liquidity > 0, "L");

        uint256 fee0 = Math.mulDiv(amount0, fee, 1e6, Math.Rounding.Ceil);
        uint256 fee1 = Math.mulDiv(amount1, fee, 1e6, Math.Rounding.Ceil);
        uint256 balance0Before = IERC20(token0).balanceOf(address(this));
        uint256 balance1Before = IERC20(token1).balanceOf(address(this));

        if (amount0 > 0) IERC20(token0).safeTransfer(recipient, amount0);
        if (amount1 > 0) IERC20(token1).safeTransfer(recipient, amount1);

        IUniswapV3FlashCallback(msg.sender).uniswapV3FlashCallback(fee0, fee1, data);

        require(balance0Before + fee0 <= IERC20(token0).balanceOf(address(this)), "F0");
        require(balance1Before + fee1 <= IERC20(token1).balanceOf(address(this)), "F1");
        locked = false;
    }
}

/// @notice Permissionless pool registry like `UniswapV3Factory`: `getPool` answers in either token order
contract MockUniswapV3Factory {
    mapping(address => mapping(address => mapping(uint24 => address))) public getPool;

    function createPool(address tokenA, address tokenB, uint24 fee) external returns (MockUniswapV3Pool pool) {
        require(tokenA != tokenB);
        (address token0, address token1) = tokenA < tokenB ? (tokenA, tokenB) : (tokenB, tokenA);
        require(getPool[token0][token1][fee] == address(0));
        pool = new MockUniswapV3Pool(token0, token1, fee);
        getPool[token0][token1][fee] = address(pool);
        getPool[token1][token0][fee] = address(pool);
    }
}
