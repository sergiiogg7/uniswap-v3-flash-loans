// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {UniswapV3Flash} from "../../src/UniswapV3Flash.sol";
import {MockERC20} from "../mocks/MockERC20.sol";
import {MockUniswapV3Factory, MockUniswapV3Pool} from "../mocks/MockUniswapV3.sol";

/// @notice Shared setup: two sorted tokens, a mock factory with one 0.3 % pool, the contract under test and a user
///         who has funds for the fees and has approved the contract
abstract contract Fixture is Test {
    uint24 internal constant FEE_LOW = 500;
    uint24 internal constant FEE_MEDIUM = 3000;
    uint256 internal constant POOL_FUNDS = 1_000_000e18;
    uint256 internal constant USER_FUNDS = 10_000e18;

    MockERC20 internal token0;
    MockERC20 internal token1;
    MockUniswapV3Factory internal factory;
    MockUniswapV3Pool internal pool;
    UniswapV3Flash internal flasher;
    address internal alice = makeAddr("alice");

    function setUp() public virtual {
        MockERC20 a = new MockERC20("Token A", "A", 18);
        MockERC20 b = new MockERC20("Token B", "B", 18);
        (token0, token1) = address(a) < address(b) ? (a, b) : (b, a);

        factory = new MockUniswapV3Factory();
        pool = factory.createPool(address(token0), address(token1), FEE_MEDIUM);
        flasher = new UniswapV3Flash(address(factory));

        token0.mint(address(pool), POOL_FUNDS);
        token1.mint(address(pool), POOL_FUNDS);
        _fund(alice);
    }

    /// @dev Gives `user` tokens to pay fees with and approves the flash contract for them
    function _fund(address user) internal {
        token0.mint(user, USER_FUNDS);
        token1.mint(user, USER_FUNDS);
        vm.startPrank(user);
        token0.approve(address(flasher), type(uint256).max);
        token1.approve(address(flasher), type(uint256).max);
        vm.stopPrank();
    }

    function _flash(address user, uint256 amount0, uint256 amount1) internal {
        vm.prank(user);
        flasher.flash(address(token0), address(token1), FEE_MEDIUM, amount0, amount1);
    }
}
