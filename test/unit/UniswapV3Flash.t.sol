// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {UniswapV3Flash} from "../../src/UniswapV3Flash.sol";
import {Fixture} from "../helpers/Fixture.sol";
import {MockERC20} from "../mocks/MockERC20.sol";
import {MockUSDT} from "../mocks/MockUSDT.sol";
import {MockFeeToken} from "../mocks/MockFeeToken.sol";
import {MockReentrantToken} from "../mocks/MockReentrantToken.sol";
import {MockUniswapV3Pool} from "../mocks/MockUniswapV3.sol";

contract UniswapV3FlashTest is Fixture {
    event FlashLoanExecuted(
        address indexed initiator, address indexed pool, uint256 amount0, uint256 amount1, uint256 fee0, uint256 fee1
    );

    address internal mallory = makeAddr("mallory");

    // ─── Constructor ─────────────────────────────

    function test_ConstructorStoresFactory() public view {
        assertEq(address(flasher.FACTORY()), address(factory));
    }

    function test_RevertWhen_FactoryIsZero() public {
        vm.expectRevert(UniswapV3Flash.ZeroAddress.selector);
        new UniswapV3Flash(address(0));
    }

    // ─── Successful loans ────────────────────────

    function test_FlashToken0ChargesOnlyTheFee() public {
        _flash(alice, 1000e18, 0);

        _assertFeesPaid(3e18, 0);
    }

    function test_FlashToken1ChargesOnlyTheFee() public {
        _flash(alice, 0, 1000e18);

        _assertFeesPaid(0, 3e18);
    }

    function test_FlashBothTokens() public {
        _flash(alice, 1000e18, 2000e18);

        _assertFeesPaid(3e18, 6e18);
    }

    function test_AmountsFollowTheirTokensInReversedOrder() public {
        vm.expectEmit(true, true, true, true, address(flasher));
        emit FlashLoanExecuted(alice, address(pool), 0, 1000e18, 0, 3e18);

        vm.prank(alice);
        flasher.flash(address(token1), address(token0), FEE_MEDIUM, 1000e18, 0);

        _assertFeesPaid(0, 3e18);
    }

    function test_EmitsFlashLoanExecuted() public {
        vm.expectEmit(true, true, true, true, address(flasher));
        emit FlashLoanExecuted(alice, address(pool), 1000e18, 2000e18, 3e18, 6e18);

        _flash(alice, 1000e18, 2000e18);
    }

    function test_FlashWholePoolBalance() public {
        _flash(alice, POOL_FUNDS, POOL_FUNDS);

        _assertFeesPaid(3000e18, 3000e18);
    }

    function test_OneWeiLoanCostsOneWei() public {
        _flash(alice, 1, 0);

        _assertFeesPaid(1, 0);
    }

    function test_ExactAllowanceIsEnough() public {
        vm.prank(alice);
        token0.approve(address(flasher), 3e18);

        _flash(alice, 1000e18, 0);

        assertEq(token0.allowance(alice, address(flasher)), 0);
    }

    function test_UsesThePoolOfTheRequestedTier() public {
        MockUniswapV3Pool lowPool = factory.createPool(address(token0), address(token1), FEE_LOW);
        token0.mint(address(lowPool), 1000e18);

        vm.prank(alice);
        flasher.flash(address(token0), address(token1), FEE_LOW, 1000e18, 0);

        assertEq(token0.balanceOf(address(lowPool)), 1000e18 + 0.5e18);
        assertEq(token0.balanceOf(address(pool)), POOL_FUNDS);
    }

    function test_QuoteFeeRoundsUp() public view {
        assertEq(flasher.quoteFee(0, FEE_MEDIUM), 0);
        assertEq(flasher.quoteFee(1, FEE_MEDIUM), 1);
        assertEq(flasher.quoteFee(1_000_000, FEE_MEDIUM), 3000);
        assertEq(flasher.quoteFee(1_000_001, FEE_MEDIUM), 3001);
        // The intermediate product does not overflow
        assertEq(flasher.quoteFee(type(uint256).max, 0), 0);
        assertGt(flasher.quoteFee(type(uint256).max, FEE_MEDIUM), 0);
    }

    // ─── Input validation ────────────────────────

    function test_RevertWhen_TokenIsZero() public {
        vm.expectRevert(UniswapV3Flash.ZeroAddress.selector);
        flasher.flash(address(0), address(token1), FEE_MEDIUM, 1, 0);

        vm.expectRevert(UniswapV3Flash.ZeroAddress.selector);
        flasher.flash(address(token0), address(0), FEE_MEDIUM, 1, 0);
    }

    function test_RevertWhen_TokensAreIdentical() public {
        vm.expectRevert(UniswapV3Flash.IdenticalTokens.selector);
        flasher.flash(address(token0), address(token0), FEE_MEDIUM, 1, 0);
    }

    function test_RevertWhen_BothAmountsAreZero() public {
        vm.expectRevert(UniswapV3Flash.ZeroAmount.selector);
        _flash(alice, 0, 0);
    }

    function test_RevertWhen_PoolDoesNotExist() public {
        vm.expectRevert(UniswapV3Flash.InvalidPool.selector);
        flasher.flash(address(token0), address(token1), FEE_LOW, 1, 0);
    }

    function test_RevertWhen_PoolHasNoLiquidity() public {
        pool.setLiquidity(0);

        vm.expectRevert(UniswapV3Flash.NoLiquidity.selector);
        _flash(alice, 1, 0);
    }

    function test_RevertWhen_AmountExceedsPoolBalance() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                IERC20Errors.ERC20InsufficientBalance.selector, address(pool), POOL_FUNDS, POOL_FUNDS + 1
            )
        );
        _flash(alice, POOL_FUNDS + 1, 0);
    }

    // ─── Fee payment ─────────────────────────────

    function test_RevertWhen_AllowanceIsOneBelowTheFee() public {
        vm.prank(alice);
        token0.approve(address(flasher), 3e18 - 1);

        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, address(flasher), 3e18 - 1, 3e18)
        );
        _flash(alice, 1000e18, 0);
    }

    function test_RevertWhen_CallerCannotAffordTheFee() public {
        vm.prank(alice);
        assertTrue(token0.transfer(mallory, USER_FUNDS));

        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, alice, 0, 3e18));
        _flash(alice, 1000e18, 0);
    }

    function test_RevertWhen_CallerHasNotApprovedEvenIfOthersHave() public {
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, address(flasher), 0, 3e18)
        );
        _flash(mallory, 1000e18, 0);

        assertEq(token0.balanceOf(alice), USER_FUNDS);
    }

    // ─── Callback authentication ─────────────────

    function test_RevertWhen_CallbackCalledByAStranger() public {
        bytes memory data = _forgedData(alice, address(token0), address(token1), FEE_MEDIUM);

        vm.prank(mallory);
        vm.expectRevert(UniswapV3Flash.UnauthorizedCallback.selector);
        flasher.uniswapV3FlashCallback(USER_FUNDS, 0, data);

        assertEq(token0.balanceOf(alice), USER_FUNDS);
    }

    function test_RevertWhen_CallbackDataPointsToNoPool() public {
        bytes memory data = _forgedData(alice, address(token0), address(token1), FEE_LOW);

        vm.prank(mallory);
        vm.expectRevert(UniswapV3Flash.UnauthorizedCallback.selector);
        flasher.uniswapV3FlashCallback(1, 0, data);
    }

    function test_RevertWhen_CallbackComesFromAnotherGenuinePool() public {
        MockUniswapV3Pool lowPool = factory.createPool(address(token0), address(token1), FEE_LOW);
        bytes memory data = _forgedData(alice, address(token0), address(token1), FEE_MEDIUM);

        vm.prank(address(lowPool));
        vm.expectRevert(UniswapV3Flash.UnauthorizedCallback.selector);
        flasher.uniswapV3FlashCallback(1, 0, data);
    }

    // ─── Tokens sent to the contract ─────────────

    function test_StrayBalanceIsNeitherSpentNorSentToThePool() public {
        token0.mint(address(flasher), 500e18);

        _flash(alice, 1000e18, 0);

        assertEq(token0.balanceOf(address(flasher)), 500e18);
        assertEq(token0.balanceOf(address(pool)), POOL_FUNDS + 3e18);
        assertEq(token0.balanceOf(alice), USER_FUNDS - 3e18);
    }

    function test_AttackerPoolCannotCollectAStrayBalance() public {
        token0.mint(address(flasher), 500e18);

        // Pool creation is permissionless: pair the stray token with a token the attacker controls
        MockERC20 fake = new MockERC20("Fake", "FAKE", 18);
        MockUniswapV3Pool attackerPool = factory.createPool(address(token0), address(fake), FEE_MEDIUM);
        fake.mint(address(attackerPool), 1e18);

        vm.startPrank(mallory);
        fake.mint(mallory, 1e18);
        fake.approve(address(flasher), type(uint256).max);
        flasher.flash(address(fake), address(token0), FEE_MEDIUM, 1e18, 0);
        vm.stopPrank();

        assertEq(token0.balanceOf(address(flasher)), 500e18);
        assertEq(token0.balanceOf(address(attackerPool)), 0);
    }

    // ─── Unusual tokens ──────────────────────────

    function test_WorksWithTokensThatReturnNothing() public {
        MockUSDT usdt = new MockUSDT();
        MockUniswapV3Pool usdtPool = factory.createPool(address(usdt), address(token0), FEE_MEDIUM);
        usdt.mint(address(usdtPool), 1_000_000e6);
        usdt.mint(alice, 3000e6);

        vm.startPrank(alice);
        usdt.approve(address(flasher), 3000e6);
        flasher.flash(address(usdt), address(token0), FEE_MEDIUM, 1_000_000e6, 0);
        vm.stopPrank();

        assertEq(usdt.balanceOf(address(usdtPool)), 1_003_000e6);
        assertEq(usdt.balanceOf(alice), 0);
        assertEq(usdt.balanceOf(address(flasher)), 0);
    }

    function test_RevertWhen_TokenChargesOnTransfer() public {
        MockFeeToken feeToken = new MockFeeToken();
        MockUniswapV3Pool feePool = factory.createPool(address(feeToken), address(token0), FEE_MEDIUM);
        feeToken.mint(address(feePool), 1000e18);
        feeToken.mint(alice, 10e18);

        vm.startPrank(alice);
        feeToken.approve(address(flasher), type(uint256).max);
        // The contract receives 99 of the 100 borrowed and cannot return them in full: the token burns 1 first,
        // leaving 98 to cover the other 99
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, address(flasher), 98e18, 99e18)
        );
        flasher.flash(address(feeToken), address(token0), FEE_MEDIUM, 100e18, 0);
        vm.stopPrank();
    }

    function test_RevertWhen_TokenReentersFlash() public {
        MockReentrantToken evil = new MockReentrantToken();
        MockUniswapV3Pool evilPool = factory.createPool(address(evil), address(token0), FEE_MEDIUM);
        evil.mint(address(evilPool), 1000e18);
        evil.arm(address(flasher), abi.encodeCall(flasher.flash, (address(evil), address(token0), FEE_MEDIUM, 1, 0)));

        vm.prank(alice);
        vm.expectRevert(ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        flasher.flash(address(evil), address(token0), FEE_MEDIUM, 100e18, 0);
    }

    // ─── Helpers ─────────────────────────────────

    /// @dev Same encoding as the contract's private `FlashData`
    function _forgedData(address initiator, address tokenA, address tokenB, uint24 poolFee)
        private
        pure
        returns (bytes memory)
    {
        return abi.encode(initiator, tokenA, tokenB, poolFee, uint256(0), uint256(0));
    }

    /// @dev The user paid exactly the fees, the pool gained exactly the fees and the contract kept nothing
    function _assertFeesPaid(uint256 fee0, uint256 fee1) private view {
        assertEq(token0.balanceOf(alice), USER_FUNDS - fee0, "user token0");
        assertEq(token1.balanceOf(alice), USER_FUNDS - fee1, "user token1");
        assertEq(token0.balanceOf(address(pool)), POOL_FUNDS + fee0, "pool token0");
        assertEq(token1.balanceOf(address(pool)), POOL_FUNDS + fee1, "pool token1");
        assertEq(token0.balanceOf(address(flasher)), 0, "contract token0");
        assertEq(token1.balanceOf(address(flasher)), 0, "contract token1");
    }
}
