// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {UniswapV3Flash} from "../../src/UniswapV3Flash.sol";
import {Fixture} from "../helpers/Fixture.sol";

contract UniswapV3FlashFuzzTest is Fixture {
    /// @dev For any amounts in either token order, the user pays exactly the rounded-up fee and nothing else moves
    function testFuzz_UserPaysExactlyTheFee(uint256 amount0, uint256 amount1, bool reversed) public {
        amount0 = bound(amount0, 0, POOL_FUNDS);
        amount1 = bound(amount1, amount0 == 0 ? 1 : 0, POOL_FUNDS);
        // 0.3 % rounded up, computed independently of the contract
        uint256 fee0 = (amount0 * 3 + 999) / 1000;
        uint256 fee1 = (amount1 * 3 + 999) / 1000;

        vm.prank(alice);
        if (reversed) {
            flasher.flash(address(token1), address(token0), FEE_MEDIUM, amount1, amount0);
        } else {
            flasher.flash(address(token0), address(token1), FEE_MEDIUM, amount0, amount1);
        }

        assertEq(token0.balanceOf(alice), USER_FUNDS - fee0);
        assertEq(token1.balanceOf(alice), USER_FUNDS - fee1);
        assertEq(token0.balanceOf(address(pool)), POOL_FUNDS + fee0);
        assertEq(token1.balanceOf(address(pool)), POOL_FUNDS + fee1);
        assertEq(token0.balanceOf(address(flasher)), 0);
        assertEq(token1.balanceOf(address(flasher)), 0);
    }

    /// @dev The quoted fee is the smallest integer not below `amount * poolFee / 1e6`
    function testFuzz_QuoteFeeIsTheCeiling(uint128 amount, uint24 poolFee) public view {
        uint256 fee = flasher.quoteFee(amount, poolFee);
        uint256 exact = uint256(amount) * poolFee;

        assertGe(fee * 1e6, exact);
        assertTrue(fee == 0 || (fee - 1) * 1e6 < exact);
    }

    /// @dev Whatever was sent to the contract earlier stays there
    function testFuzz_StrayBalanceStays(uint256 stray, uint256 amount) public {
        stray = bound(stray, 0, type(uint128).max);
        amount = bound(amount, 1, POOL_FUNDS);
        token0.mint(address(flasher), stray);

        _flash(alice, amount, 0);

        assertEq(token0.balanceOf(address(flasher)), stray);
    }

    /// @dev Only the registered pool can call the callback, whatever the data says
    function testFuzz_RevertWhen_CallbackCallerIsNotThePool(address caller, uint256 fee0) public {
        vm.assume(caller != address(pool));
        bytes memory data = abi.encode(alice, address(token0), address(token1), FEE_MEDIUM, uint256(0), uint256(0));

        vm.prank(caller);
        vm.expectRevert(UniswapV3Flash.UnauthorizedCallback.selector);
        flasher.uniswapV3FlashCallback(fee0, 0, data);
    }
}
