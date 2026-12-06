// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {UniswapV3Flash} from "../../src/UniswapV3Flash.sol";

/// @title UniswapV3FlashForkTest - Fork tests against real Uniswap V3 on Ethereum mainnet
/// @notice Optional: without a fork (no `--fork-url`) every test is skipped, so the regular CI needs no RPC endpoint.
///
/// TO RUN THESE TESTS:
///   forge test --match-path "test/fork/*" --fork-url https://ethereum-rpc.publicnode.com -vvv
///   or, with MAINNET_RPC_URL set: forge test --match-path "test/fork/*" --fork-url mainnet -vvv
contract UniswapV3FlashForkTest is Test {
    using SafeERC20 for IERC20;

    address constant WETH = 0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2;
    address constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
    address constant USDT = 0xdAC17F958D2ee523a2206206994597C13D831ec7;
    address constant FACTORY = 0x1F98431c8aD98523631AE4a59f267346ea31F984;
    uint24 constant FEE_MEDIUM = 3000; // 0.30%

    UniswapV3Flash flasher;
    address alice = makeAddr("alice");

    function setUp() public {
        if (FACTORY.code.length == 0) vm.skip(true);
        flasher = new UniswapV3Flash(FACTORY);
    }

    function test_FlashLoanChargesOnlyTheFee() public {
        _approveFee(USDC, 3000e6);

        vm.prank(alice);
        flasher.flash(USDC, WETH, FEE_MEDIUM, 1_000_000e6, 0);

        _assertSpent(USDC);
    }

    function test_FlashLoanBothTokensInReversedOrder() public {
        _approveFee(WETH, 0.03e18);
        _approveFee(USDC, 300e6);

        vm.prank(alice);
        flasher.flash(WETH, USDC, FEE_MEDIUM, 10e18, 100_000e6);

        _assertSpent(WETH);
        _assertSpent(USDC);
    }

    /// @dev The real USDT returns nothing from `transfer` and `transferFrom`
    function test_FlashLoanWithRealUsdt() public {
        _approveFee(USDT, 300e6);

        vm.prank(alice);
        flasher.flash(WETH, USDT, FEE_MEDIUM, 0, 100_000e6);

        _assertSpent(USDT);
    }

    /// @dev `quoteFee` matches what the real pool charges, including the rounding up of a 1 wei loan
    function test_OneWeiLoanCostsOneWei() public {
        _approveFee(WETH, 1);

        vm.prank(alice);
        flasher.flash(WETH, USDC, FEE_MEDIUM, 1, 0);

        _assertSpent(WETH);
    }

    function _approveFee(address token, uint256 fee) private {
        deal(token, alice, fee);
        vm.prank(alice);
        IERC20(token).forceApprove(address(flasher), fee);
    }

    /// @dev Alice was funded with exactly the fee, so she ends with nothing, and the contract keeps nothing
    function _assertSpent(address token) private view {
        assertEq(IERC20(token).balanceOf(alice), 0, "fee spent");
        assertEq(IERC20(token).balanceOf(address(flasher)), 0, "nothing left in the contract");
    }
}
