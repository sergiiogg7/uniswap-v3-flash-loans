// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {UniswapV3Arbitrage} from "../../src/UniswapV3Arbitrage.sol";
import {ArbitrageFixture} from "../helpers/ArbitrageFixture.sol";
import {MockUSDT} from "../mocks/MockUSDT.sol";
import {MockReentrantToken} from "../mocks/MockReentrantToken.sol";
import {MockUniswapV3Pool} from "../mocks/MockUniswapV3.sol";

contract UniswapV3ArbitrageTest is ArbitrageFixture {
    event ArbitrageExecuted(
        address indexed initiator,
        address indexed tokenBorrow,
        address indexed tokenTrade,
        uint256 amount,
        uint256 profit
    );

    address internal bob = makeAddr("bob");

    // ─── Constructor ─────────────────────────────

    function test_ConstructorStoresFactoryAndRouter() public view {
        assertEq(address(arb.FACTORY()), address(factory));
        assertEq(address(arb.ROUTER()), address(router));
    }

    function test_RevertWhen_ConstructorGetsZero() public {
        vm.expectRevert(UniswapV3Arbitrage.ZeroAddress.selector);
        new UniswapV3Arbitrage(address(0), address(router));

        vm.expectRevert(UniswapV3Arbitrage.ZeroAddress.selector);
        new UniswapV3Arbitrage(address(factory), address(0));
    }

    // ─── Successful arbitrage ────────────────────

    function test_ProfitGoesToTheCallerWhoPaysNothing() public {
        // bob has no tokens and approves nothing
        vm.prank(bob);
        uint256 profit = arb.arbitrage(_params(AMOUNT, 1));

        assertEq(profit, PROFIT);
        assertEq(token0.balanceOf(bob), PROFIT);
        assertEq(token0.balanceOf(address(pool)), POOL_FUNDS + LOAN_FEE);
        _assertContractIsClean();
    }

    function test_BorrowToken1() public {
        UniswapV3Arbitrage.ArbitrageParams memory p = _params(AMOUNT, 1);
        (p.tokenBorrow, p.tokenTrade) = (p.tokenTrade, p.tokenBorrow);

        vm.prank(bob);
        arb.arbitrage(p);

        assertEq(token1.balanceOf(bob), PROFIT);
        assertEq(token1.balanceOf(address(pool)), POOL_FUNDS + LOAN_FEE);
        assertEq(token0.balanceOf(address(pool)), POOL_FUNDS);
        _assertContractIsClean();
    }

    function test_EmitsArbitrageExecuted() public {
        vm.expectEmit(true, true, true, true, address(arb));
        emit ArbitrageExecuted(bob, address(token0), address(token1), AMOUNT, PROFIT);

        vm.prank(bob);
        arb.arbitrage(_params(AMOUNT, 1));
    }

    function test_ProfitExactlyAtTheMinimum() public {
        vm.prank(bob);
        assertEq(arb.arbitrage(_params(AMOUNT, PROFIT)), PROFIT);
    }

    function test_BreakEvenWithZeroMinimum() public {
        // 2000 token1 sold at 0.5015 return exactly the loan plus its fee
        router.setRate(address(token1), FEE_HIGH, 0.5015e18);

        vm.prank(bob);
        assertEq(arb.arbitrage(_params(AMOUNT, 0)), 0);

        assertEq(token0.balanceOf(bob), 0);
        _assertContractIsClean();
    }

    function test_UnusedBorrowedTokenCountsAsReturned() public {
        // The first pool only takes 90 % of the loan: 1800 token1 at 0.6 give 1080, plus the 100 never sold
        router.setFillBps(FEE_LOW, 9000);
        router.setRate(address(token1), FEE_HIGH, 0.6e18);

        vm.prank(bob);
        assertEq(arb.arbitrage(_params(AMOUNT, 1)), 177e18);

        _assertContractIsClean();
    }

    function test_UnsoldTradeTokenGoesToTheCaller() public {
        // The second pool only takes 99 % of the 2000 token1
        router.setFillBps(FEE_HIGH, 9900);

        vm.prank(bob);
        uint256 profit = arb.arbitrage(_params(AMOUNT, 1));

        assertEq(profit, 86e18);
        assertEq(token0.balanceOf(bob), 86e18);
        assertEq(token1.balanceOf(bob), 20e18);
        _assertContractIsClean();
    }

    // ─── Not profitable enough ───────────────────

    function test_RevertWhen_ProfitIsBelowTheMinimum() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                UniswapV3Arbitrage.InsufficientProfit.selector, 1100e18, AMOUNT + LOAN_FEE + PROFIT + 1
            )
        );
        arb.arbitrage(_params(AMOUNT, PROFIT + 1));
    }

    function test_RevertWhen_OneWeiShortOfRepaying() public {
        router.setRate(address(token1), FEE_HIGH, 0.5015e18);
        // One wei more of loan needs one wei more of rounded-up fee, which the swaps do not return
        vm.expectRevert(
            abi.encodeWithSelector(
                UniswapV3Arbitrage.InsufficientProfit.selector, AMOUNT + LOAN_FEE + 1, AMOUNT + LOAN_FEE + 2
            )
        );
        arb.arbitrage(_params(AMOUNT + 1, 0));
    }

    function test_RevertWhen_TradeLosesMoney() public {
        router.setRate(address(token1), FEE_HIGH, 0.45e18);

        vm.expectRevert(
            abi.encodeWithSelector(UniswapV3Arbitrage.InsufficientProfit.selector, 900e18, AMOUNT + LOAN_FEE)
        );
        arb.arbitrage(_params(AMOUNT, 0));
    }

    // ─── Input validation ────────────────────────

    function test_RevertWhen_TokenIsZero() public {
        UniswapV3Arbitrage.ArbitrageParams memory p = _params(AMOUNT, 1);
        p.tokenBorrow = address(0);
        vm.expectRevert(UniswapV3Arbitrage.ZeroAddress.selector);
        arb.arbitrage(p);

        p = _params(AMOUNT, 1);
        p.tokenTrade = address(0);
        vm.expectRevert(UniswapV3Arbitrage.ZeroAddress.selector);
        arb.arbitrage(p);
    }

    function test_RevertWhen_TokensAreIdentical() public {
        UniswapV3Arbitrage.ArbitrageParams memory p = _params(AMOUNT, 1);
        p.tokenTrade = p.tokenBorrow;

        vm.expectRevert(UniswapV3Arbitrage.IdenticalTokens.selector);
        arb.arbitrage(p);
    }

    function test_RevertWhen_AmountIsZero() public {
        vm.expectRevert(UniswapV3Arbitrage.ZeroAmount.selector);
        arb.arbitrage(_params(0, 0));
    }

    function test_RevertWhen_BothSwapsUseTheSamePool() public {
        UniswapV3Arbitrage.ArbitrageParams memory p = _params(AMOUNT, 1);
        p.secondFee = p.firstFee;

        vm.expectRevert(UniswapV3Arbitrage.IdenticalPools.selector);
        arb.arbitrage(p);
    }

    function test_RevertWhen_ASwapUsesTheLoanPool() public {
        UniswapV3Arbitrage.ArbitrageParams memory p = _params(AMOUNT, 1);
        p.firstFee = p.loanFee;
        vm.expectRevert(UniswapV3Arbitrage.LoanPoolUsedForSwap.selector);
        arb.arbitrage(p);

        p = _params(AMOUNT, 1);
        p.secondFee = p.loanFee;
        vm.expectRevert(UniswapV3Arbitrage.LoanPoolUsedForSwap.selector);
        arb.arbitrage(p);
    }

    function test_RevertWhen_LoanPoolDoesNotExist() public {
        UniswapV3Arbitrage.ArbitrageParams memory p = _params(AMOUNT, 1);
        p.loanFee = 100;

        vm.expectRevert(UniswapV3Arbitrage.InvalidPool.selector);
        arb.arbitrage(p);
    }

    function test_RevertWhen_LoanPoolHasNoLiquidity() public {
        pool.setLiquidity(0);

        vm.expectRevert(UniswapV3Arbitrage.NoLiquidity.selector);
        arb.arbitrage(_params(AMOUNT, 1));
    }

    function test_RevertWhen_SwapPoolDoesNotExist() public {
        UniswapV3Arbitrage.ArbitrageParams memory p = _params(AMOUNT, 1);
        p.firstFee = 100;

        vm.expectRevert(bytes("no pool"));
        arb.arbitrage(p);
    }

    function test_RevertWhen_AmountExceedsLoanPoolBalance() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                IERC20Errors.ERC20InsufficientBalance.selector, address(pool), POOL_FUNDS, POOL_FUNDS + 1
            )
        );
        arb.arbitrage(_params(POOL_FUNDS + 1, 1));
    }

    // ─── Tokens sent to the contract ─────────────

    function test_StrayBalancesStay() public {
        token0.mint(address(arb), 500e18);
        token1.mint(address(arb), 700e18);

        vm.prank(bob);
        arb.arbitrage(_params(AMOUNT, 1));

        assertEq(token0.balanceOf(bob), PROFIT);
        assertEq(token1.balanceOf(bob), 0);
        assertEq(token0.balanceOf(address(arb)), 500e18);
        assertEq(token1.balanceOf(address(arb)), 700e18);
    }

    function test_RevertWhen_OnlyTheStrayBalanceCouldCoverALoss() public {
        token0.mint(address(arb), 500e18);
        router.setRate(address(token1), FEE_HIGH, 0.45e18);

        vm.expectRevert(
            abi.encodeWithSelector(UniswapV3Arbitrage.InsufficientProfit.selector, 900e18, AMOUNT + LOAN_FEE)
        );
        arb.arbitrage(_params(AMOUNT, 0));
    }

    // ─── Callback authentication ─────────────────

    function test_RevertWhen_CallbackCalledByAStranger() public {
        token0.mint(address(arb), AMOUNT);
        bytes memory data = abi.encode(_params(AMOUNT, 0), uint256(0));

        vm.prank(bob);
        vm.expectRevert(UniswapV3Arbitrage.UnauthorizedCallback.selector);
        arb.uniswapV3FlashCallback(0, 0, data);

        assertEq(token0.balanceOf(address(arb)), AMOUNT);
    }

    // ─── Unusual tokens ──────────────────────────

    function test_WorksWithTokensThatReturnNothing() public {
        MockUSDT usdt = new MockUSDT();
        MockUniswapV3Pool loanPool = factory.createPool(address(usdt), address(token0), FEE_MEDIUM);
        factory.createPool(address(usdt), address(token0), FEE_LOW);
        factory.createPool(address(usdt), address(token0), FEE_HIGH);
        usdt.mint(address(loanPool), POOL_FUNDS);
        usdt.mint(address(router), ROUTER_FUNDS);
        _setRates(address(usdt), 2e18, address(token0), 0.55e18);
        // A partial fill leaves an allowance behind, which USDT only lets you change through zero
        router.setFillBps(FEE_LOW, 9900);
        router.setFillBps(FEE_HIGH, 9900);

        UniswapV3Arbitrage.ArbitrageParams memory p = _params(AMOUNT, 1);
        p.tokenBorrow = address(usdt);
        p.tokenTrade = address(token0);

        vm.startPrank(bob);
        uint256 profit = arb.arbitrage(p);
        arb.arbitrage(p);
        vm.stopPrank();

        assertEq(usdt.balanceOf(bob), 2 * profit);
        assertEq(usdt.allowance(address(arb), address(router)), 0);
        assertEq(usdt.balanceOf(address(arb)), 0);
    }

    function test_RevertWhen_TokenReentersArbitrage() public {
        MockReentrantToken evil = new MockReentrantToken();
        MockUniswapV3Pool loanPool = factory.createPool(address(evil), address(token0), FEE_MEDIUM);
        evil.mint(address(loanPool), POOL_FUNDS);

        UniswapV3Arbitrage.ArbitrageParams memory p = _params(AMOUNT, 1);
        p.tokenBorrow = address(evil);
        p.tokenTrade = address(token0);
        evil.arm(address(arb), abi.encodeCall(arb.arbitrage, (p)));

        vm.expectRevert(ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        arb.arbitrage(p);
    }

    // ─── Helpers ─────────────────────────────────

    function _assertContractIsClean() private view {
        assertEq(token0.balanceOf(address(arb)), 0, "contract token0");
        assertEq(token1.balanceOf(address(arb)), 0, "contract token1");
        assertEq(token0.allowance(address(arb), address(router)), 0, "allowance token0");
        assertEq(token1.allowance(address(arb), address(router)), 0, "allowance token1");
    }
}
