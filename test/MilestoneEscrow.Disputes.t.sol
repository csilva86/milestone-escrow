// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "forge-std/Test.sol";
import {MilestoneEscrow} from "../src/MilestoneEscrow.sol";
import {MockUSDC} from "../src/test/MockUSDC.sol";

/// M3: disputes - the client disputes within the response window, the arbiter rules - and the
/// access matrix: every function refuses every role but its own.
contract MilestoneEscrowDisputesTest is Test {
    MilestoneEscrow internal escrow;
    MockUSDC internal usdc;

    address internal client = makeAddr("client");
    address internal consultant = makeAddr("consultant");
    address internal arbiter = makeAddr("arbiter");
    address internal stranger = makeAddr("stranger");

    uint256 internal constant M1 = 3_000e6;
    uint256 internal constant M2 = 5_000e6;
    uint256 internal constant TOTAL = M1 + M2;
    uint256 internal constant WINDOW = 14 days;
    uint256 internal constant RULING = 24 hours;

    uint256 internal id;

    event MilestoneDisputed(uint256 indexed id, uint256 indexed index, uint256 ruleBy);
    event RulingWindowExpired(uint256 indexed id, uint256 indexed index);
    event MilestoneRefunded(uint256 indexed id, uint256 indexed index, uint256 amount);
    event DisputeResolved(uint256 indexed id, uint256 indexed index, bool paidConsultant);
    event MilestoneReleased(
        uint256 indexed id,
        uint256 indexed index,
        uint256 amount,
        MilestoneEscrow.ReleaseReason reason
    );
    event AgreementCompleted(uint256 indexed id);

    function setUp() public {
        vm.warp(1_800_000_000);
        escrow = new MilestoneEscrow();
        usdc = new MockUSDC();
        usdc.mint(client, 1_000_000e6);
        vm.prank(client);
        usdc.approve(address(escrow), type(uint256).max);
        id = _createFunded();
    }

    // ---------- helpers ----------

    function _createFunded() internal returns (uint256 newId) {
        uint256[] memory amounts = new uint256[](2);
        amounts[0] = M1;
        amounts[1] = M2;
        vm.prank(client);
        newId = escrow.createAgreement(consultant, arbiter, usdc, amounts);
        vm.prank(consultant);
        escrow.accept(newId);
        vm.prank(client);
        escrow.fund(newId);
    }

    function _submit() internal {
        vm.prank(consultant);
        escrow.submitMilestone(id);
    }

    function _dispute() internal {
        vm.prank(client);
        escrow.disputeMilestone(id);
    }

    function _rule(bool payConsultant) internal {
        vm.prank(arbiter);
        escrow.resolveDispute(id, payConsultant);
    }

    function _milestoneStatus(uint256 index)
        internal
        view
        returns (MilestoneEscrow.MilestoneStatus s)
    {
        (, s,) = escrow.getMilestone(id, index);
    }

    function _wrongMilestone(uint256 index, MilestoneEscrow.MilestoneStatus s)
        internal
        pure
        returns (bytes memory)
    {
        return abi.encodeWithSelector(MilestoneEscrow.WrongMilestoneStatus.selector, index, s);
    }

    // ---------- dispute ----------

    function test_dispute_marksTheMilestone() public {
        _submit();
        vm.expectEmit(address(escrow));
        emit MilestoneDisputed(id, 0, block.timestamp + RULING);
        _dispute();

        (uint64 disputedAt, uint256 ruleBy) = escrow.getDispute(id, 0);
        assertEq(disputedAt, block.timestamp);
        assertEq(ruleBy, block.timestamp + RULING);
        assertEq(uint256(_milestoneStatus(0)), uint256(MilestoneEscrow.MilestoneStatus.Disputed));
        assertEq(escrow.currentMilestone(id), 0);
        assertEq(escrow.heldAmount(id), TOTAL);
    }

    function test_dispute_revertsBeforeSubmission() public {
        vm.prank(client);
        vm.expectRevert(_wrongMilestone(0, MilestoneEscrow.MilestoneStatus.Pending));
        escrow.disputeMilestone(id);
    }

    function test_dispute_revertsTwice() public {
        _submit();
        _dispute();
        vm.prank(client);
        vm.expectRevert(_wrongMilestone(0, MilestoneEscrow.MilestoneStatus.Disputed));
        escrow.disputeMilestone(id);
    }

    function test_dispute_worksUpToTheLastSecondOfTheWindow() public {
        _submit();
        vm.warp(block.timestamp + WINDOW - 1);
        _dispute();
        assertEq(uint256(_milestoneStatus(0)), uint256(MilestoneEscrow.MilestoneStatus.Disputed));
    }

    function test_dispute_revertsOnceTheWindowCloses() public {
        _submit();
        uint256 closedAt = block.timestamp + WINDOW;
        vm.warp(closedAt);
        vm.prank(client);
        vm.expectRevert(
            abi.encodeWithSelector(MilestoneEscrow.ResponseWindowClosed.selector, closedAt)
        );
        escrow.disputeMilestone(id);
    }

    function test_dispute_blocksTheTimeoutRelease() public {
        _submit();
        _dispute();
        vm.warp(block.timestamp + 365 days);
        vm.prank(consultant);
        vm.expectRevert(_wrongMilestone(0, MilestoneEscrow.MilestoneStatus.Disputed));
        escrow.claimAfterTimeout(id);
    }

    function test_dispute_blocksApprovalAndTheNextSubmission() public {
        _submit();
        _dispute();
        vm.prank(client);
        vm.expectRevert(_wrongMilestone(0, MilestoneEscrow.MilestoneStatus.Disputed));
        escrow.approveMilestone(id);
        vm.prank(consultant);
        vm.expectRevert(_wrongMilestone(0, MilestoneEscrow.MilestoneStatus.Disputed));
        escrow.submitMilestone(id);
    }

    // ---------- ruling ----------

    function test_ruling_paysTheConsultant() public {
        _submit();
        _dispute();
        vm.expectEmit(address(escrow));
        emit DisputeResolved(id, 0, true);
        vm.expectEmit(address(escrow));
        emit MilestoneReleased(id, 0, M1, MilestoneEscrow.ReleaseReason.ArbiterRuling);
        _rule(true);

        assertEq(uint256(_milestoneStatus(0)), uint256(MilestoneEscrow.MilestoneStatus.Released));
        assertEq(escrow.withdrawable(usdc, consultant), M1);
        assertEq(escrow.withdrawable(usdc, client), 0);
        assertEq(escrow.currentMilestone(id), 1);
    }

    function test_ruling_refundsTheClient() public {
        _submit();
        _dispute();
        vm.expectEmit(address(escrow));
        emit DisputeResolved(id, 0, false);
        vm.expectEmit(address(escrow));
        emit MilestoneRefunded(id, 0, M1);
        _rule(false);

        assertEq(uint256(_milestoneStatus(0)), uint256(MilestoneEscrow.MilestoneStatus.Refunded));
        assertEq(escrow.withdrawable(usdc, client), M1);
        assertEq(escrow.withdrawable(usdc, consultant), 0);
        assertEq(escrow.currentMilestone(id), 1);
        assertEq(escrow.heldAmount(id), M2);
    }

    function test_ruling_theClientWithdrawsTheRefund() public {
        _submit();
        _dispute();
        _rule(false);
        uint256 before = usdc.balanceOf(client);
        vm.prank(client);
        escrow.withdraw(usdc);
        assertEq(usdc.balanceOf(client), before + M1);
    }

    function test_ruling_theArbiterNeverReceivesFunds() public {
        _submit();
        _dispute();
        _rule(true);
        assertEq(escrow.withdrawable(usdc, arbiter), 0);
        assertEq(usdc.balanceOf(arbiter), 0);
        vm.prank(arbiter);
        vm.expectRevert(MilestoneEscrow.NothingToWithdraw.selector);
        escrow.withdraw(usdc);
    }

    function test_ruling_revertsWithoutADispute() public {
        _submit();
        vm.prank(arbiter);
        vm.expectRevert(_wrongMilestone(0, MilestoneEscrow.MilestoneStatus.Submitted));
        escrow.resolveDispute(id, true);
    }

    function test_ruling_revertsTwice() public {
        _submit();
        _dispute();
        _rule(true);
        vm.prank(arbiter);
        vm.expectRevert(_wrongMilestone(1, MilestoneEscrow.MilestoneStatus.Pending));
        escrow.resolveDispute(id, false);
        assertEq(escrow.withdrawable(usdc, consultant), M1);
        assertEq(escrow.withdrawable(usdc, client), 0);
    }

    function test_ruling_onTheLastMilestoneCompletesTheAgreement() public {
        _submit();
        vm.prank(client);
        escrow.approveMilestone(id);
        _submit();
        _dispute();
        vm.expectEmit(address(escrow));
        emit AgreementCompleted(id);
        _rule(false);

        (,,,, MilestoneEscrow.Status s,) = escrow.getAgreement(id);
        assertEq(uint256(s), uint256(MilestoneEscrow.Status.Completed));
        assertEq(escrow.withdrawable(usdc, consultant), M1);
        assertEq(escrow.withdrawable(usdc, client), M2);
        assertEq(escrow.heldAmount(id), 0);
    }

    function test_ruling_anArbiterOfAnotherAgreementCannotRule() public {
        address otherArbiter = makeAddr("otherArbiter");
        uint256[] memory amounts = new uint256[](2);
        amounts[0] = M1;
        amounts[1] = M2;
        vm.prank(client);
        escrow.createAgreement(consultant, otherArbiter, usdc, amounts);

        _submit();
        _dispute();
        vm.prank(otherArbiter);
        vm.expectRevert(MilestoneEscrow.NotArbiter.selector);
        escrow.resolveDispute(id, false);
    }

    /// Whatever happens to each milestone, the consultant's and the client's credits add up to
    /// exactly the deposit, and nothing is left held.
    function testFuzz_everyOutcome_splitsExactlyTheDeposit(uint256 path) public {
        uint256 toConsultant;
        uint256 toClient;
        uint256[2] memory amounts = [M1, M2];
        for (uint256 i; i < 2; ++i) {
            _submit();
            uint256 choice = (path >> (8 * i)) % 5;
            if (choice == 0) {
                vm.prank(client);
                escrow.approveMilestone(id);
                toConsultant += amounts[i];
            } else if (choice == 1) {
                vm.warp(block.timestamp + WINDOW);
                vm.prank(consultant);
                escrow.claimAfterTimeout(id);
                toConsultant += amounts[i];
            } else if (choice == 4) {
                _dispute();
                vm.warp(block.timestamp + RULING);
                vm.prank(stranger);
                escrow.refundAfterRulingWindow(id);
                toClient += amounts[i];
            } else {
                _dispute();
                _rule(choice == 2);
                if (choice == 2) toConsultant += amounts[i];
                else toClient += amounts[i];
            }
        }
        assertEq(escrow.withdrawable(usdc, consultant), toConsultant);
        assertEq(escrow.withdrawable(usdc, client), toClient);
        assertEq(toConsultant + toClient, TOTAL);
        assertEq(escrow.heldAmount(id), 0);
        assertEq(escrow.withdrawable(usdc, arbiter), 0);
    }

    // ---------- ruling window (24 hours) ----------

    function test_ruling_worksUpToTheLastSecondOfTheWindow() public {
        _submit();
        _dispute();
        vm.warp(block.timestamp + RULING - 1);
        _rule(true);
        assertEq(escrow.withdrawable(usdc, consultant), M1);
    }

    function test_ruling_revertsOnceTheWindowCloses() public {
        _submit();
        _dispute();
        uint256 closedAt = block.timestamp + RULING;
        vm.warp(closedAt);
        vm.prank(arbiter);
        vm.expectRevert(
            abi.encodeWithSelector(MilestoneEscrow.RulingWindowClosed.selector, closedAt)
        );
        escrow.resolveDispute(id, true);
    }

    function test_rulingTimeout_refundsTheClient() public {
        _submit();
        _dispute();
        vm.warp(block.timestamp + RULING);

        vm.expectEmit(address(escrow));
        emit RulingWindowExpired(id, 0);
        vm.expectEmit(address(escrow));
        emit MilestoneRefunded(id, 0, M1);
        vm.prank(stranger);
        escrow.refundAfterRulingWindow(id);

        assertEq(uint256(_milestoneStatus(0)), uint256(MilestoneEscrow.MilestoneStatus.Refunded));
        assertEq(escrow.withdrawable(usdc, client), M1);
        assertEq(escrow.withdrawable(usdc, consultant), 0);
        assertEq(escrow.withdrawable(usdc, stranger), 0);
        assertEq(escrow.currentMilestone(id), 1);
    }

    function test_rulingTimeout_anyoneCanTriggerIt() public {
        address[4] memory everyone = [client, consultant, arbiter, stranger];
        for (uint256 i; i < 4; ++i) {
            uint256 other = _createFunded();
            vm.prank(consultant);
            escrow.submitMilestone(other);
            vm.prank(client);
            escrow.disputeMilestone(other);
            vm.warp(block.timestamp + RULING);
            vm.prank(everyone[i]);
            escrow.refundAfterRulingWindow(other);
            assertEq(escrow.currentMilestone(other), 1);
        }
    }

    function test_rulingTimeout_revertsOneSecondEarly() public {
        _submit();
        _dispute();
        uint256 expiresAt = block.timestamp + RULING;
        vm.warp(expiresAt - 1);
        vm.expectRevert(
            abi.encodeWithSelector(MilestoneEscrow.RulingWindowOpen.selector, expiresAt)
        );
        escrow.refundAfterRulingWindow(id);
    }

    function test_rulingTimeout_revertsWithoutADispute() public {
        _submit();
        vm.warp(block.timestamp + 365 days);
        vm.expectRevert(_wrongMilestone(0, MilestoneEscrow.MilestoneStatus.Submitted));
        escrow.refundAfterRulingWindow(id);
    }

    function test_rulingTimeout_revertsAfterTheArbiterRuled() public {
        _submit();
        _dispute();
        _rule(true);
        vm.warp(block.timestamp + RULING);
        vm.expectRevert(_wrongMilestone(1, MilestoneEscrow.MilestoneStatus.Pending));
        escrow.refundAfterRulingWindow(id);
        assertEq(escrow.withdrawable(usdc, client), 0);
    }

    function testFuzz_ruling_exactlyOneOfRulingOrTimeoutIsPossible(uint256 wait) public {
        wait = bound(wait, 0, 3 days);
        _submit();
        _dispute();
        vm.warp(block.timestamp + wait);

        vm.prank(arbiter);
        (bool ruled,) = address(escrow).call(abi.encodeCall(escrow.resolveDispute, (id, true)));
        if (ruled) {
            assertLt(wait, RULING);
        } else {
            assertGe(wait, RULING);
            escrow.refundAfterRulingWindow(id);
        }
        assertEq(escrow.currentMilestone(id), 1);
        assertEq(escrow.withdrawable(usdc, consultant) + escrow.withdrawable(usdc, client), M1);
    }

    // ---------- access matrix ----------

    /// Every state-changing function, called by every role that is not its own, reverts with
    /// that function's role error, whatever state the milestone is in.
    function test_accessMatrix_everyFunctionRefusesEveryOtherRole() public {
        _submit();
        _dispute();
        address[4] memory everyone = [client, consultant, arbiter, stranger];

        for (uint256 i; i < 4; ++i) {
            address who = everyone[i];
            if (who != consultant) {
                _expectRole(
                    who, abi.encodeCall(escrow.accept, (id)), MilestoneEscrow.NotConsultant.selector
                );
                _expectRole(
                    who,
                    abi.encodeCall(escrow.submitMilestone, (id)),
                    MilestoneEscrow.NotConsultant.selector
                );
                _expectRole(
                    who,
                    abi.encodeCall(escrow.claimAfterTimeout, (id)),
                    MilestoneEscrow.NotConsultant.selector
                );
            }
            if (who != client) {
                _expectRole(
                    who, abi.encodeCall(escrow.fund, (id)), MilestoneEscrow.NotClient.selector
                );
                _expectRole(
                    who, abi.encodeCall(escrow.cancel, (id)), MilestoneEscrow.NotClient.selector
                );
                _expectRole(
                    who,
                    abi.encodeCall(escrow.approveMilestone, (id)),
                    MilestoneEscrow.NotClient.selector
                );
                _expectRole(
                    who,
                    abi.encodeCall(escrow.disputeMilestone, (id)),
                    MilestoneEscrow.NotClient.selector
                );
            }
            if (who != arbiter) {
                _expectRole(
                    who,
                    abi.encodeCall(escrow.resolveDispute, (id, true)),
                    MilestoneEscrow.NotArbiter.selector
                );
                _expectRole(
                    who,
                    abi.encodeCall(escrow.resolveDispute, (id, false)),
                    MilestoneEscrow.NotArbiter.selector
                );
            }
        }
    }

    function _expectRole(address who, bytes memory call, bytes4 roleError) internal {
        vm.prank(who);
        (bool ok, bytes memory reason) = address(escrow).call(call);
        assertFalse(ok, "call by a wrong role succeeded");
        assertEq(bytes4(reason), roleError, "wrong error for a wrong role");
    }
}
