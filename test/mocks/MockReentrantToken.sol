// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice ERC-20 whose `transfer` makes one call chosen by the test, to re-enter a contract in the middle of an
///         operation. The revert of that call is bubbled up
contract MockReentrantToken is ERC20 {
    address public target;
    bytes public payload;
    bool public attack;

    constructor() ERC20("Reentrant", "RE") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function arm(address target_, bytes calldata payload_) external {
        target = target_;
        payload = payload_;
        attack = true;
    }

    function transfer(address to, uint256 value) public override returns (bool) {
        if (attack) {
            attack = false;
            (bool ok, bytes memory returned) = target.call(payload);
            if (!ok) {
                assembly ("memory-safe") {
                    revert(add(returned, 32), mload(returned))
                }
            }
        }
        return super.transfer(to, value);
    }
}
