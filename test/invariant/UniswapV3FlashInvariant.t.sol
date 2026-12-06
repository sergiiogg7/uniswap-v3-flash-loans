// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {UniswapV3Flash} from "../../src/UniswapV3Flash.sol";
import {Fixture} from "../helpers/Fixture.sol";
import {MockERC20} from "../mocks/MockERC20.sol";

/// @notice Random loans by several users, in either token order, mixed with random donations to the contract
/// @dev Ghost variables add up what each token should have cost and what was donated
contract InvFlashHandler is Test {
    UniswapV3Flash public immutable FLASHER;
    MockERC20 public immutable TOKEN0;
    MockERC20 public immutable TOKEN1;

    address[3] public users;

    uint256 public ghostFees0;
    uint256 public ghostFees1;
    uint256 public ghostDonated0;
    uint256 public ghostDonated1;

    constructor(UniswapV3Flash flasher_, MockERC20 token0_, MockERC20 token1_, address[3] memory users_) {
        FLASHER = flasher_;
        TOKEN0 = token0_;
        TOKEN1 = token1_;
        users = users_;
    }

    function flash(uint256 userSeed, uint256 amount0, uint256 amount1, bool reversed) external {
        amount0 = bound(amount0, 0, 10_000e18);
        amount1 = bound(amount1, amount0 == 0 ? 1 : 0, 10_000e18);
        address user = users[userSeed % users.length];

        vm.prank(user);
        if (reversed) {
            FLASHER.flash(address(TOKEN1), address(TOKEN0), 3000, amount1, amount0);
        } else {
            FLASHER.flash(address(TOKEN0), address(TOKEN1), 3000, amount0, amount1);
        }

        ghostFees0 += (amount0 * 3 + 999) / 1000;
        ghostFees1 += (amount1 * 3 + 999) / 1000;
    }

    function donate(uint256 amount0, uint256 amount1) external {
        amount0 = bound(amount0, 0, 1000e18);
        amount1 = bound(amount1, 0, 1000e18);
        TOKEN0.mint(address(FLASHER), amount0);
        TOKEN1.mint(address(FLASHER), amount1);
        ghostDonated0 += amount0;
        ghostDonated1 += amount1;
    }
}

/// @notice Invariants of `UniswapV3Flash`
contract UniswapV3FlashInvariantTest is Fixture {
    InvFlashHandler internal handler;
    address[3] internal users;

    function setUp() public override {
        super.setUp();
        users = [alice, makeAddr("bob"), makeAddr("carol")];
        _fund(users[1]);
        _fund(users[2]);

        handler = new InvFlashHandler(flasher, token0, token1, users);
        targetContract(address(handler));
    }

    /// @dev The contract balance is exactly what was donated to it: loans add and take nothing
    function invariant_ContractHoldsOnlyDonations() public view {
        assertEq(token0.balanceOf(address(flasher)), handler.ghostDonated0());
        assertEq(token1.balanceOf(address(flasher)), handler.ghostDonated1());
    }

    /// @dev The pool balance is its initial funds plus the fees of every loan
    function invariant_PoolGainsExactlyTheFees() public view {
        assertEq(token0.balanceOf(address(pool)), POOL_FUNDS + handler.ghostFees0());
        assertEq(token1.balanceOf(address(pool)), POOL_FUNDS + handler.ghostFees1());
    }

    /// @dev What the users have lost between them is exactly the fees
    function invariant_UsersPayExactlyTheFees() public view {
        uint256 held0;
        uint256 held1;
        for (uint256 i = 0; i < users.length; i++) {
            held0 += token0.balanceOf(users[i]);
            held1 += token1.balanceOf(users[i]);
        }
        assertEq(held0, users.length * USER_FUNDS - handler.ghostFees0());
        assertEq(held1, users.length * USER_FUNDS - handler.ghostFees1());
    }
}
