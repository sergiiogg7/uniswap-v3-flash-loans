// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test, console2} from "forge-std/Test.sol";
import {UniswapV3Flash} from "../../src/UniswapV3Flash.sol";
import {IUniswapV3Pool} from "@uniswap/v3-core/contracts/interfaces/IUniswapV3Pool.sol";
import {IUniswapV3Factory} from "@uniswap/v3-core/contracts/interfaces/IUniswapV3Factory.sol";

/// @title UniswapV3FlashTest - Fork tests against real Uniswap V3 on Ethereum mainnet
/// @notice These tests fork mainnet and interact with the real Uniswap V3 contracts.
///
/// @notice These tests fork mainnet and interact with the real Uniswap V3 contracts.
///
/// TO RUN THESE TESTS (pick one):
///
///   1. Using a public RPC (free, no API key needed):
///      forge test --fork-url https://ethereum-rpc.publicnode.com -vvv
///
///   2. Using Alchemy (faster, requires free API key from https://www.alchemy.com):
///      forge test --fork-url https://eth-mainnet.g.alchemy.com/v2/YOUR_KEY -vvv
///
///   3. Using an env variable + foundry.toml [rpc_endpoints]:
///      export MAINNET_RPC_URL="https://eth-mainnet.g.alchemy.com/v2/YOUR_KEY"
///      forge test --fork-url mainnet -vvv
///
contract UniswapV3FlashTest is Test {
    // ─── Mainnet Addresses ───────────────────────
    address constant WETH = 0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2;
    address constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;

    address constant FACTORY = 0x1F98431c8aD98523631AE4a59f267346ea31F984;

    // ─── Fee Tiers ───────────────────────────────
    uint24 constant FEE_MEDIUM = 3000; // 0.30%

    // ─── Contracts ───────────────────────────────
    UniswapV3Flash flashContract;

    // ─── Setup ───────────────────────────────────
    function setUp() public {
        // Deploy our interaction contracts
        flashContract = new UniswapV3Flash(FACTORY);
    }

    // ═════════════════════════════════════════════════════════════════════
    // 3: FLASH LOANS
    // ═════════════════════════════════════════════════════════════════════

    /// @notice Execute a flash loan: borrow USDC and repay with fee
    function test_flashLoanAndRepay() public {
        uint256 borrowAmount = 1_000_000e6; // Borrow 1M USDC

        // Calculate the fee: borrowAmount * poolFee / 1_000_000
        // For 0.3% pool: 1_000_000 * 3000 / 1_000_000 = 3000 USDC
        address pool = IUniswapV3Factory(FACTORY).getPool(USDC, WETH, FEE_MEDIUM);
        uint24 poolFee = IUniswapV3Pool(pool).fee();
        uint256 expectedFee = (borrowAmount * poolFee) / 1_000_000;

        // Fund the flash contract with enough to repay the fee
        // (In a real scenario, the flash loan profit would cover the fee)
        deal(USDC, address(flashContract), borrowAmount + expectedFee);

        // Execute flash loan: borrow USDC (token0 in USDC/WETH pool since USDC < WETH)
        flashContract.flash(USDC, WETH, FEE_MEDIUM, borrowAmount, 0);

        // The flash loan completed successfully (no revert = success)
        console2.log("Flash loan succeeded. Borrowed USDC:", borrowAmount / 1e6, "Fee:", expectedFee / 1e6);
    }

    /// @notice Flash loan with both tokens
    function test_flashLoanBothTokens() public {
        uint256 borrowUsdc = 100_000e6;
        uint256 borrowWeth = 10e18;

        address pool = IUniswapV3Factory(FACTORY).getPool(USDC, WETH, FEE_MEDIUM);
        uint24 poolFee = IUniswapV3Pool(pool).fee();

        uint256 feeUsdc = (borrowUsdc * poolFee) / 1_000_000;
        uint256 feeWeth = (borrowWeth * poolFee) / 1_000_000;

        // Fund the flash contract to cover repayment
        deal(USDC, address(flashContract), borrowUsdc + feeUsdc);
        deal(WETH, address(flashContract), borrowWeth + feeWeth);

        flashContract.flash(USDC, WETH, FEE_MEDIUM, borrowUsdc, borrowWeth);

        console2.log("Dual flash loan succeeded. USDC fee:", feeUsdc, "WETH fee:", feeWeth);
    }

    /// @notice Flash loan reverts with invalid pool
    function test_flashLoanRevertsWithInvalidPool() public {
        vm.expectRevert(UniswapV3Flash.InvalidPool.selector);
        // Use a non-existent pool (WETH/WETH)
        flashContract.flash(WETH, WETH, FEE_MEDIUM, 1e18, 0);
    }
}
