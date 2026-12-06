// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {UniswapV3Flash} from "../src/UniswapV3Flash.sol";
import {MockERC20} from "../test/mocks/MockERC20.sol";
import {MockUniswapV3Factory, MockUniswapV3Pool} from "../test/mocks/MockUniswapV3.sol";

/// @notice Deploys on a local Anvil node: two mock tokens, a mock factory with a funded 0.3 % pool and the flash
///         contract, and gives Anvil's account 1 some tokens to pay fees with
/// @dev Uses Anvil's PUBLIC development keys. Never use them on a real network.
///      forge script script/LocalDeploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast
contract LocalDeploy is Script {
    uint256 internal constant ANVIL_KEY_0 = 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80;
    /// @dev Anvil's account 1, the demo user
    address internal constant DEMO_USER = 0x70997970C51812dc3A010C7d01b50e0d17dc79C8;
    uint256 internal constant POOL_FUNDS = 1_000_000e18;
    uint256 internal constant USER_FUNDS = 100e18;

    function run() external returns (UniswapV3Flash flasher, MockUniswapV3Pool pool, MockERC20 weth, MockERC20 usdc) {
        vm.startBroadcast(ANVIL_KEY_0);
        weth = new MockERC20("Wrapped Ether", "WETH", 18);
        usdc = new MockERC20("USD Coin", "USDC", 18);
        MockUniswapV3Factory factory = new MockUniswapV3Factory();
        pool = factory.createPool(address(weth), address(usdc), 3000);
        flasher = new UniswapV3Flash(address(factory));

        weth.mint(address(pool), POOL_FUNDS);
        usdc.mint(address(pool), POOL_FUNDS);
        weth.mint(DEMO_USER, USER_FUNDS);
        vm.stopBroadcast();

        console.log("FLASH=%s", address(flasher));
        console.log("POOL=%s", address(pool));
        console.log("WETH=%s", address(weth));
        console.log("USDC=%s", address(usdc));
        console.log("USER=%s", DEMO_USER);
    }
}
