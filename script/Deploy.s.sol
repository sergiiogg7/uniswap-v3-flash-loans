// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {UniswapV3Flash} from "../src/UniswapV3Flash.sol";
import {UniswapV3Arbitrage} from "../src/UniswapV3Arbitrage.sol";

/// @notice Deploys `UniswapV3Flash` and `UniswapV3Arbitrage` with the addresses read from the environment (see
///         `.env.example`)
/// @dev forge script script/Deploy.s.sol --rpc-url $RPC_URL --broadcast
///      On Ethereum mainnet the Uniswap V3 factory is 0x1F98431c8aD98523631AE4a59f267346ea31F984 and the original
///      `SwapRouter` (not `SwapRouter02`) is 0xE592427A0AEce92De3Edee1F18E0157C05861564. Check Uniswap's deployment
///      docs for any other network.
contract Deploy is Script {
    function run() external returns (UniswapV3Flash flasher, UniswapV3Arbitrage arb) {
        uint256 deployerKey = vm.envUint("PRIVATE_KEY");
        address factory = vm.envAddress("UNISWAP_V3_FACTORY");
        address router = vm.envAddress("SWAP_ROUTER");

        vm.startBroadcast(deployerKey);
        flasher = new UniswapV3Flash(factory);
        arb = new UniswapV3Arbitrage(factory, router);
        vm.stopBroadcast();

        console.log("UniswapV3Flash", address(flasher));
        console.log("UniswapV3Arbitrage", address(arb));
    }
}
