// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {UniswapV3Arbitrage} from "../../src/UniswapV3Arbitrage.sol";
import {MockSwapRouter} from "../mocks/MockSwapRouter.sol";
import {Fixture} from "./Fixture.sol";

/// @notice Three pools of the same pair: the 0.3 % one lends, and the 0.05 % and 1 % ones disagree on the price.
///         Borrowing 1000 of either token returns 1100 after the two swaps, so the profit is 97 after the 3 loan fee.
abstract contract ArbitrageFixture is Fixture {
    uint24 internal constant FEE_HIGH = 10_000;
    uint256 internal constant ROUTER_FUNDS = 1e40;
    uint256 internal constant AMOUNT = 1000e18;
    uint256 internal constant LOAN_FEE = 3e18;
    uint256 internal constant PROFIT = 97e18;

    MockSwapRouter internal router;
    UniswapV3Arbitrage internal arb;

    function setUp() public virtual override {
        super.setUp();
        factory.createPool(address(token0), address(token1), FEE_LOW);
        factory.createPool(address(token0), address(token1), FEE_HIGH);
        router = new MockSwapRouter(factory);
        arb = new UniswapV3Arbitrage(address(factory), address(router));

        token0.mint(address(router), ROUTER_FUNDS);
        token1.mint(address(router), ROUTER_FUNDS);
        _setRates(address(token0), 2e18, address(token1), 0.55e18);
        _setRates(address(token1), 2e18, address(token0), 0.55e18);
    }

    /// @dev First swap on the 0.05 % pool at `firstRate`, second on the 1 % pool at `secondRate`
    function _setRates(address borrowed, uint256 firstRate, address traded, uint256 secondRate) internal {
        router.setRate(borrowed, FEE_LOW, firstRate);
        router.setRate(traded, FEE_HIGH, secondRate);
    }

    /// @dev Borrow token0 from the 0.3 % pool, sell it on the 0.05 % one and buy it back on the 1 % one
    function _params(uint256 amount, uint256 minProfit)
        internal
        view
        returns (UniswapV3Arbitrage.ArbitrageParams memory)
    {
        return UniswapV3Arbitrage.ArbitrageParams({
            tokenBorrow: address(token0),
            tokenTrade: address(token1),
            loanFee: FEE_MEDIUM,
            firstFee: FEE_LOW,
            secondFee: FEE_HIGH,
            amount: amount,
            minProfit: minProfit
        });
    }
}
