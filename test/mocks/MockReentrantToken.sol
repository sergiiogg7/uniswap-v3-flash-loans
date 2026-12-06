// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {UniswapV3Flash} from "../../src/UniswapV3Flash.sol";

/// @notice ERC-20 whose `transfer` calls back into `UniswapV3Flash` while a loan is in progress, for tests only
contract MockReentrantToken is ERC20 {
    UniswapV3Flash public target;
    address public otherToken;
    bool public attack;

    constructor() ERC20("Reentrant", "RE") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function arm(UniswapV3Flash target_, address otherToken_) external {
        target = target_;
        otherToken = otherToken_;
        attack = true;
    }

    function transfer(address to, uint256 value) public override returns (bool) {
        if (attack) {
            attack = false;
            target.flash(address(this), otherToken, 3000, 1, 0);
        }
        return super.transfer(to, value);
    }
}
