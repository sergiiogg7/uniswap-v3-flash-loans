// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {UniswapV3Flash} from "../src/UniswapV3Flash.sol";

/// @notice Deploys `UniswapV3Flash` with the factory address read from the environment (see `.env.example`)
/// @dev forge script script/Deploy.s.sol --rpc-url $RPC_URL --broadcast
///      The Uniswap V3 factory is at 0x1F98431c8aD98523631AE4a59f267346ea31F984 on Ethereum mainnet. Check Uniswap's
///      deployment docs for the address on any other network.
contract Deploy is Script {
    function run() external returns (UniswapV3Flash flasher) {
        uint256 deployerKey = vm.envUint("PRIVATE_KEY");
        address factory = vm.envAddress("UNISWAP_V3_FACTORY");

        vm.startBroadcast(deployerKey);
        flasher = new UniswapV3Flash(factory);
        vm.stopBroadcast();

        console.log("UniswapV3Flash", address(flasher));
    }
}
