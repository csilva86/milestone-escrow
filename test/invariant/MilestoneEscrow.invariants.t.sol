// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test, console} from "forge-std/Test.sol";
import {MilestoneEscrow} from "../../src/MilestoneEscrow.sol";
import {MockUSDC} from "../../src/test/MockUSDC.sol";
import {EscrowHandler} from "./EscrowHandler.sol";

/// M4: the money rules, checked after every random sequence of calls the handler makes.
contract MilestoneEscrowInvariantTest is Test {
    MilestoneEscrow internal escrow;
    MockUSDC internal usdc;
    EscrowHandler internal handler;

    function setUp() public {
        vm.warp(1_800_000_000);
        escrow = new MilestoneEscrow();
        usdc = new MockUSDC();
        handler = new EscrowHandler(escrow, usdc);
        targetContract(address(handler));
    }

    /// Every token the escrow holds is accounted for: still held in an agreement, or released or
    /// refunded and waiting to be withdrawn. No more, no less.
    function invariant_balanceIsHeldPlusWithdrawable() public view {
        uint256 held;
        for (uint256 i; i < handler.idCount(); ++i) {
            held += escrow.heldAmount(handler.ids(i));
        }
        uint256 owed;
        address[] memory everyone = handler.actors();
        for (uint256 i; i < everyone.length; ++i) {
            owed += escrow.withdrawable(usdc, everyone[i]);
        }
        assertEq(usdc.balanceOf(address(escrow)), held + owed);
    }

    /// Money in minus money out equals what the escrow holds: nothing leaks, nothing is created.
    function invariant_depositsMinusWithdrawalsEqualBalance() public view {
        assertEq(
            usdc.balanceOf(address(escrow)), handler.ghostDeposited() - handler.ghostWithdrawn()
        );
    }

    /// The arbiter never holds or receives money.
    function invariant_arbitersNeverReceiveFunds() public view {
        for (uint256 i; i < handler.arbiterCount(); ++i) {
            address arbiter = handler.arbiters(i);
            assertEq(escrow.withdrawable(usdc, arbiter), 0);
            assertEq(usdc.balanceOf(arbiter), 0);
        }
    }

    /// In every agreement, each milestone is settled at most once: paid, refunded and held add up
    /// to the total, and the agreement is completed exactly when the last milestone is settled.
    function invariant_eachAgreementAddsUp() public view {
        for (uint256 i; i < handler.idCount(); ++i) {
            uint256 id = handler.ids(i);
            (,,,, MilestoneEscrow.Status status, uint256 total) = escrow.getAgreement(id);
            uint256[] memory amounts = escrow.milestoneAmounts(id);
            uint256 current = escrow.currentMilestone(id);
            uint256 settled;
            uint256 open;
            for (uint256 j; j < amounts.length; ++j) {
                (, MilestoneEscrow.MilestoneStatus s,) = escrow.getMilestone(id, j);
                bool done = s == MilestoneEscrow.MilestoneStatus.Released
                    || s == MilestoneEscrow.MilestoneStatus.Refunded;
                if (done) {
                    settled += amounts[j];
                    assertLt(j, current, "a settled milestone is behind the current one");
                } else {
                    open += amounts[j];
                    assertGe(j, current, "an open milestone is at or after the current one");
                }
            }
            assertEq(settled + open, total);
            assertLe(current, amounts.length);
            assertEq(current == amounts.length, status == MilestoneEscrow.Status.Completed);
            if (status == MilestoneEscrow.Status.Funded) assertEq(escrow.heldAmount(id), open);
            if (status == MilestoneEscrow.Status.Cancelled) assertEq(settled, 0);
        }
    }

    /// Someone with no role in an agreement never gets a role's function through.
    function invariant_strangersNeverSucceed() public view {
        assertEq(handler.calls("strangerSucceeded"), 0);
        assertEq(escrow.withdrawable(usdc, handler.stranger()), 0);
    }

    /// Shows how much of the contract the random runs reached (`forge test -vv`).
    function afterInvariant() external view {
        string[11] memory names = [
            "create",
            "fund",
            "cancel",
            "submit",
            "approve",
            "timeout",
            "dispute",
            "rule",
            "rulingTimeout",
            "withdraw",
            "warp"
        ];
        for (uint256 i; i < names.length; ++i) {
            console.log(names[i], handler.calls(names[i]));
        }
    }
}
