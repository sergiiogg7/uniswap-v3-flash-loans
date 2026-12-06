// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {UniswapV3Arbitrage} from "../../src/UniswapV3Arbitrage.sol";
import {ArbitrageFixture} from "../helpers/ArbitrageFixture.sol";

contract UniswapV3ArbitrageFuzzTest is ArbitrageFixture {
    /// @dev For any prices, amount and minimum: either the caller receives exactly what is left after the loan and its
    ///      fee, and at least the minimum, or the whole transaction reverts
    function testFuzz_ProfitOrNothing(
        uint256 amount,
        uint256 firstRate,
        uint256 secondRate,
        uint256 minProfit,
        bool borrowToken1
    ) public {
        amount = bound(amount, 1e6, POOL_FUNDS);
        firstRate = bound(firstRate, 0.5e18, 2e18);
        secondRate = bound(secondRate, 0.5e18, 2e18);
        minProfit = bound(minProfit, 0, amount);

        UniswapV3Arbitrage.ArbitrageParams memory p = _params(amount, minProfit);
        if (borrowToken1) (p.tokenBorrow, p.tokenTrade) = (p.tokenTrade, p.tokenBorrow);
        _setRates(p.tokenBorrow, firstRate, p.tokenTrade, secondRate);

        // The expected result, computed independently of the contract
        uint256 returned = amount * firstRate / 1e18 * secondRate / 1e18;
        uint256 owed = amount + (amount * 3 + 999) / 1000;

        if (returned < owed + minProfit) {
            vm.expectRevert(
                abi.encodeWithSelector(UniswapV3Arbitrage.InsufficientProfit.selector, returned, owed + minProfit)
            );
            arb.arbitrage(p);
        } else {
            address caller = makeAddr("caller");
            vm.prank(caller);
            assertEq(arb.arbitrage(p), returned - owed);

            (uint256 paid, uint256 other) = borrowToken1
                ? (token1.balanceOf(caller), token0.balanceOf(caller))
                : (token0.balanceOf(caller), token1.balanceOf(caller));
            assertEq(paid, returned - owed);
            assertEq(other, 0);
        }
    }

    /// @dev Only the registered loan pool can call the callback
    function testFuzz_RevertWhen_CallbackCallerIsNotTheLoanPool(address caller) public {
        vm.assume(caller != address(pool));
        bytes memory data = abi.encode(_params(AMOUNT, 0), uint256(0));

        vm.prank(caller);
        vm.expectRevert(UniswapV3Arbitrage.UnauthorizedCallback.selector);
        arb.uniswapV3FlashCallback(0, 0, data);
    }
}
