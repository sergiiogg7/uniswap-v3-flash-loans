// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {UniswapV3Arbitrage} from "../../src/UniswapV3Arbitrage.sol";
import {ArbitrageFixture} from "../helpers/ArbitrageFixture.sol";
import {MockERC20} from "../mocks/MockERC20.sol";
import {MockSwapRouter} from "../mocks/MockSwapRouter.sol";

/// @notice Random prices (some profitable, some not), amounts, directions, partial fills and donations
/// @dev Ghost variables add up, over the successful arbitrages only, the loan fees and the profits
contract InvArbitrageHandler is Test {
    UniswapV3Arbitrage public immutable ARB;
    MockSwapRouter public immutable ROUTER;
    MockERC20 public immutable TOKEN0;
    MockERC20 public immutable TOKEN1;
    address public immutable CALLER = makeAddr("searcher");

    uint256 public ghostFees0;
    uint256 public ghostFees1;
    uint256 public ghostProfit0;
    uint256 public ghostProfit1;
    uint256 public ghostDonated0;
    uint256 public ghostDonated1;

    constructor(UniswapV3Arbitrage arb_, MockSwapRouter router_, MockERC20 token0_, MockERC20 token1_) {
        ARB = arb_;
        ROUTER = router_;
        TOKEN0 = token0_;
        TOKEN1 = token1_;
    }

    function arbitrage(uint256 amount, uint256 firstRate, uint256 secondRate, uint256 fill, bool borrowToken1)
        external
    {
        amount = bound(amount, 1e6, 10_000e18);
        (address borrowed, address traded) =
            borrowToken1 ? (address(TOKEN1), address(TOKEN0)) : (address(TOKEN0), address(TOKEN1));
        ROUTER.setRate(borrowed, 500, bound(firstRate, 1.95e18, 2.1e18));
        ROUTER.setRate(traded, 10_000, bound(secondRate, 0.49e18, 0.53e18));
        ROUTER.setFillBps(10_000, bound(fill, 9900, 10_000));

        vm.prank(CALLER);
        try ARB.arbitrage(UniswapV3Arbitrage.ArbitrageParams(borrowed, traded, 3000, 500, 10_000, amount, 0)) returns (
            uint256 profit
        ) {
            uint256 fee = (amount * 3 + 999) / 1000;
            if (borrowToken1) {
                ghostFees1 += fee;
                ghostProfit1 += profit;
            } else {
                ghostFees0 += fee;
                ghostProfit0 += profit;
            }
        } catch (bytes memory reason) {
            // Not being profitable is the only acceptable failure
            // Truncating to the first 4 bytes is the point: that is the error selector
            // forge-lint: disable-next-line(unsafe-typecast)
            assertEq(bytes4(reason), UniswapV3Arbitrage.InsufficientProfit.selector);
        }
    }

    function donate(uint256 amount0, uint256 amount1) external {
        amount0 = bound(amount0, 0, 1000e18);
        amount1 = bound(amount1, 0, 1000e18);
        TOKEN0.mint(address(ARB), amount0);
        TOKEN1.mint(address(ARB), amount1);
        ghostDonated0 += amount0;
        ghostDonated1 += amount1;
    }
}

/// @notice Invariants of `UniswapV3Arbitrage`
contract UniswapV3ArbitrageInvariantTest is ArbitrageFixture {
    InvArbitrageHandler internal handler;

    function setUp() public override {
        super.setUp();
        handler = new InvArbitrageHandler(arb, router, token0, token1);
        targetContract(address(handler));
    }

    /// @dev The contract balance is exactly what was donated to it: no trade adds or takes anything
    function invariant_ContractHoldsOnlyDonations() public view {
        assertEq(token0.balanceOf(address(arb)), handler.ghostDonated0());
        assertEq(token1.balanceOf(address(arb)), handler.ghostDonated1());
    }

    /// @dev The loan pool gains exactly the fees of the successful arbitrages
    function invariant_LoanPoolGainsExactlyTheFees() public view {
        assertEq(token0.balanceOf(address(pool)), POOL_FUNDS + handler.ghostFees0());
        assertEq(token1.balanceOf(address(pool)), POOL_FUNDS + handler.ghostFees1());
    }

    /// @dev The caller starts with nothing and holds at least the profits (plus any unsold trade token)
    function invariant_CallerNeverLoses() public view {
        assertGe(token0.balanceOf(handler.CALLER()), handler.ghostProfit0());
        assertGe(token1.balanceOf(handler.CALLER()), handler.ghostProfit1());
    }

    /// @dev No allowance to the router survives a call
    function invariant_NoResidualAllowance() public view {
        assertEq(token0.allowance(address(arb), address(router)), 0);
        assertEq(token1.allowance(address(arb), address(router)), 0);
    }
}
