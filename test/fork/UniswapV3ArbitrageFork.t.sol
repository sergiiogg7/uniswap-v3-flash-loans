// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test, console2} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {UniswapV3Arbitrage} from "../../src/UniswapV3Arbitrage.sol";
import {ISwapRouter} from "../../src/interfaces/ISwapRouter.sol";

/// @notice Arbitrage against the real Uniswap V3 pools on a mainnet fork. Optional: skipped without a fork.
///         forge test --match-path "test/fork/*" --fork-url https://ethereum-rpc.publicnode.com -vvv
contract UniswapV3ArbitrageForkTest is Test {
    address constant WETH = 0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2;
    address constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
    address constant FACTORY = 0x1F98431c8aD98523631AE4a59f267346ea31F984;
    address constant ROUTER = 0xE592427A0AEce92De3Edee1F18E0157C05861564;

    UniswapV3Arbitrage arb;
    address searcher = makeAddr("searcher");

    function setUp() public {
        if (FACTORY.code.length == 0) vm.skip(true);
        arb = new UniswapV3Arbitrage(FACTORY, ROUTER);
    }

    /// @dev A large sale of WETH makes it cheap in the 1 % pool: buy it there and sell it in the 0.05 % pool
    function test_ProfitsFromARealPriceGap() public {
        _dumpWethIn1PercentPool(20e18);

        vm.prank(searcher);
        uint256 profit = arb.arbitrage(_params(20_000e6, 1));

        assertGt(profit, 0);
        assertEq(IERC20(USDC).balanceOf(searcher), profit);
        assertEq(IERC20(USDC).balanceOf(address(arb)), 0);
        assertEq(IERC20(WETH).balanceOf(address(arb)), 0);
        console2.log("USDC profit on a 20,000 loan:", profit / 1e6);
    }

    /// @dev Without a gap the swap fees cannot be recovered
    function test_RevertWhen_ThereIsNoPriceGap() public {
        vm.expectPartialRevert(UniswapV3Arbitrage.InsufficientProfit.selector);
        arb.arbitrage(_params(20_000e6, 0));
    }

    /// @dev Borrow USDC from the 0.3 % pool, buy WETH in the 1 % pool, sell it in the 0.05 % pool
    function _params(uint256 amount, uint256 minProfit)
        private
        pure
        returns (UniswapV3Arbitrage.ArbitrageParams memory)
    {
        return UniswapV3Arbitrage.ArbitrageParams(USDC, WETH, 3000, 10_000, 500, amount, minProfit);
    }

    function _dumpWethIn1PercentPool(uint256 amount) private {
        address whale = makeAddr("whale");
        deal(WETH, whale, amount);
        vm.startPrank(whale);
        IERC20(WETH).approve(ROUTER, amount);
        ISwapRouter(ROUTER)
            .exactInputSingle(
                ISwapRouter.ExactInputSingleParams(WETH, USDC, 10_000, whale, block.timestamp, amount, 0, 0)
            );
        vm.stopPrank();
    }
}
