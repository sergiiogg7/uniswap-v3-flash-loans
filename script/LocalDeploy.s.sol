// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {UniswapV3Flash} from "../src/UniswapV3Flash.sol";
import {UniswapV3Arbitrage} from "../src/UniswapV3Arbitrage.sol";
import {MockERC20} from "../test/mocks/MockERC20.sol";
import {MockSwapRouter} from "../test/mocks/MockSwapRouter.sol";
import {MockUniswapV3Factory, MockUniswapV3Pool} from "../test/mocks/MockUniswapV3.sol";

/// @notice Deploys on a local Anvil node: two mock tokens, a mock factory with three WETH/USDC pools, a mock router
///         where two of them disagree on the price, and both contracts. Anvil's account 1 gets WETH to pay flash fees
/// @dev Uses Anvil's PUBLIC development keys. Never use them on a real network.
///      forge script script/LocalDeploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast
///      Prices: the 0.05 % pool gives 2 USDC per WETH sold and the 1 % pool gives 0.55 WETH per USDC sold, so an
///      arbitrage borrowing WETH from the 0.3 % pool returns 10 % more than it borrowed, before the loan fee.
contract LocalDeploy is Script {
    uint256 internal constant ANVIL_KEY_0 = 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80;
    /// @dev Anvil's account 1, the demo user
    address internal constant DEMO_USER = 0x70997970C51812dc3A010C7d01b50e0d17dc79C8;
    uint256 internal constant POOL_FUNDS = 1_000_000e18;
    uint256 internal constant USER_FUNDS = 100e18;

    function run() external {
        vm.startBroadcast(ANVIL_KEY_0);
        MockERC20 weth = new MockERC20("Wrapped Ether", "WETH", 18);
        MockERC20 usdc = new MockERC20("USD Coin", "USDC", 18);
        MockUniswapV3Factory factory = new MockUniswapV3Factory();
        MockUniswapV3Pool pool = factory.createPool(address(weth), address(usdc), 3000);
        factory.createPool(address(weth), address(usdc), 500);
        factory.createPool(address(weth), address(usdc), 10_000);

        MockSwapRouter router = new MockSwapRouter(factory);
        router.setRate(address(weth), 500, 2e18);
        router.setRate(address(usdc), 10_000, 0.55e18);

        UniswapV3Flash flasher = new UniswapV3Flash(address(factory));
        UniswapV3Arbitrage arb = new UniswapV3Arbitrage(address(factory), address(router));

        weth.mint(address(pool), POOL_FUNDS);
        usdc.mint(address(pool), POOL_FUNDS);
        weth.mint(address(router), POOL_FUNDS);
        usdc.mint(address(router), POOL_FUNDS);
        weth.mint(DEMO_USER, USER_FUNDS);
        vm.stopBroadcast();

        console.log("FLASH=%s", address(flasher));
        console.log("ARB=%s", address(arb));
        console.log("POOL=%s", address(pool));
        console.log("WETH=%s", address(weth));
        console.log("USDC=%s", address(usdc));
        console.log("USER=%s", DEMO_USER);
    }
}
