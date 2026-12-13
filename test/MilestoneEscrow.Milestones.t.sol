// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "forge-std/Test.sol";
import {MilestoneEscrow} from "../src/MilestoneEscrow.sol";
import {MockUSDC} from "../src/test/MockUSDC.sol";

/// M2: milestones in order - submit, approve, release after the response window, withdraw.
contract MilestoneEscrowMilestonesTest is Test {
    MilestoneEscrow internal escrow;
    MockUSDC internal usdc;

    address internal client = makeAddr("client");
    address internal consultant = makeAddr("consultant");
    address internal arbiter = makeAddr("arbiter");
    address internal stranger = makeAddr("stranger");

    uint256 internal constant M1 = 3_000e6;
    uint256 internal constant M2 = 5_000e6;
    uint256 internal constant M3 = 2_000e6;
    uint256 internal constant TOTAL = M1 + M2 + M3;
    uint256 internal constant WINDOW = 14 days;

    uint256 internal id;

    event MilestoneSubmitted(uint256 indexed id, uint256 indexed index, uint256 respondBy);
    event MilestoneReleased(
        uint256 indexed id,
        uint256 indexed index,
        uint256 amount,
        MilestoneEscrow.ReleaseReason reason
    );
    event AgreementCompleted(uint256 indexed id);
    event Withdrawn(address indexed account, address indexed token, uint256 amount);

    function setUp() public {
        vm.warp(1_800_000_000);
        escrow = new MilestoneEscrow();
        usdc = new MockUSDC();
        usdc.mint(client, 1_000_000e6);
        vm.prank(client);
        usdc.approve(address(escrow), type(uint256).max);
        id = _createFunded(_amounts());
    }

    // ---------- helpers ----------

    function _amounts() internal pure returns (uint256[] memory a) {
        a = new uint256[](3);
        a[0] = M1;
        a[1] = M2;
        a[2] = M3;
    }

    function _createFunded(uint256[] memory amounts) internal returns (uint256 newId) {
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

    function _approve() internal {
        vm.prank(client);
        escrow.approveMilestone(id);
    }

    function _milestoneStatus(uint256 index)
        internal
        view
        returns (MilestoneEscrow.MilestoneStatus s)
    {
        (, s,) = escrow.getMilestone(id, index);
    }

    function _status() internal view returns (MilestoneEscrow.Status s) {
        (,,,, s,) = escrow.getAgreement(id);
    }

    function _wrongMilestone(uint256 index, MilestoneEscrow.MilestoneStatus s)
        internal
        pure
        returns (bytes memory)
    {
        return abi.encodeWithSelector(MilestoneEscrow.WrongMilestoneStatus.selector, index, s);
    }

    function _wrongStatus(MilestoneEscrow.Status s) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(MilestoneEscrow.WrongStatus.selector, s);
    }

    // ---------- submit ----------

    function test_submit_marksTheFirstMilestoneAndStartsTheWindow() public {
        vm.expectEmit(address(escrow));
        emit MilestoneSubmitted(id, 0, block.timestamp + WINDOW);
        _submit();

        (uint256 amount, MilestoneEscrow.MilestoneStatus s, uint64 at) = escrow.getMilestone(id, 0);
        assertEq(amount, M1);
        assertEq(uint256(s), uint256(MilestoneEscrow.MilestoneStatus.Submitted));
        assertEq(at, block.timestamp);
        assertEq(escrow.currentMilestone(id), 0);
    }

    function test_submit_revertsForAnyoneButTheConsultant() public {
        address[3] memory others = [client, arbiter, stranger];
        for (uint256 i; i < 3; ++i) {
            vm.prank(others[i]);
            vm.expectRevert(MilestoneEscrow.NotConsultant.selector);
            escrow.submitMilestone(id);
        }
    }

    function test_submit_revertsTwice() public {
        _submit();
        vm.prank(consultant);
        vm.expectRevert(_wrongMilestone(0, MilestoneEscrow.MilestoneStatus.Submitted));
        escrow.submitMilestone(id);
    }

    function test_submit_revertsBeforeTheDeposit() public {
        vm.prank(client);
        uint256 unfunded = escrow.createAgreement(consultant, arbiter, usdc, _amounts());
        vm.prank(consultant);
        escrow.accept(unfunded);

        vm.prank(consultant);
        vm.expectRevert(_wrongStatus(MilestoneEscrow.Status.Accepted));
        escrow.submitMilestone(unfunded);
    }

    function test_submit_revertsAfterCompletion() public {
        for (uint256 i; i < 3; ++i) {
            _submit();
            _approve();
        }
        vm.prank(consultant);
        vm.expectRevert(_wrongStatus(MilestoneEscrow.Status.Completed));
        escrow.submitMilestone(id);
    }

    // ---------- approve ----------

    function test_approve_creditsTheConsultantAndMovesOn() public {
        _submit();
        vm.expectEmit(address(escrow));
        emit MilestoneReleased(id, 0, M1, MilestoneEscrow.ReleaseReason.Approved);
        _approve();

        assertEq(uint256(_milestoneStatus(0)), uint256(MilestoneEscrow.MilestoneStatus.Released));
        assertEq(escrow.currentMilestone(id), 1);
        assertEq(escrow.withdrawable(usdc, consultant), M1);
        assertEq(escrow.heldAmount(id), M2 + M3);
    }

    function test_approve_movesNoTokens() public {
        _submit();
        _approve();
        assertEq(usdc.balanceOf(address(escrow)), TOTAL);
        assertEq(usdc.balanceOf(consultant), 0);
    }

    function test_approve_revertsBeforeSubmission() public {
        vm.prank(client);
        vm.expectRevert(_wrongMilestone(0, MilestoneEscrow.MilestoneStatus.Pending));
        escrow.approveMilestone(id);
    }

    function test_approve_revertsForAnyoneButTheClient() public {
        _submit();
        address[3] memory others = [consultant, arbiter, stranger];
        for (uint256 i; i < 3; ++i) {
            vm.prank(others[i]);
            vm.expectRevert(MilestoneEscrow.NotClient.selector);
            escrow.approveMilestone(id);
        }
    }

    function test_approve_cannotPayTheSameMilestoneTwice() public {
        _submit();
        _approve();
        vm.prank(client);
        vm.expectRevert(_wrongMilestone(1, MilestoneEscrow.MilestoneStatus.Pending));
        escrow.approveMilestone(id);
        assertEq(escrow.withdrawable(usdc, consultant), M1);
    }

    // ---------- order ----------

    function test_milestonesGoInOrder() public {
        _submit();
        _approve();
        _submit();
        (, MilestoneEscrow.MilestoneStatus second,) = escrow.getMilestone(id, 1);
        (, MilestoneEscrow.MilestoneStatus third,) = escrow.getMilestone(id, 2);
        assertEq(uint256(second), uint256(MilestoneEscrow.MilestoneStatus.Submitted));
        assertEq(uint256(third), uint256(MilestoneEscrow.MilestoneStatus.Pending));
    }

    function test_theLastReleaseCompletesTheAgreement() public {
        _submit();
        _approve();
        _submit();
        _approve();
        _submit();
        vm.expectEmit(address(escrow));
        emit AgreementCompleted(id);
        _approve();

        assertEq(uint256(_status()), uint256(MilestoneEscrow.Status.Completed));
        assertEq(escrow.currentMilestone(id), 3);
        assertEq(escrow.heldAmount(id), 0);
        assertEq(escrow.withdrawable(usdc, consultant), TOTAL);
    }

    // ---------- response window ----------

    function test_timeout_releasesAfterFourteenDays() public {
        _submit();
        vm.warp(block.timestamp + WINDOW);

        vm.expectEmit(address(escrow));
        emit MilestoneReleased(id, 0, M1, MilestoneEscrow.ReleaseReason.ResponseWindowExpired);
        vm.prank(consultant);
        escrow.claimAfterTimeout(id);

        assertEq(escrow.withdrawable(usdc, consultant), M1);
        assertEq(escrow.currentMilestone(id), 1);
    }

    function test_timeout_revertsOneSecondEarly() public {
        _submit();
        uint256 releasableAt = block.timestamp + WINDOW;
        vm.warp(releasableAt - 1);
        vm.prank(consultant);
        vm.expectRevert(
            abi.encodeWithSelector(MilestoneEscrow.ResponseWindowOpen.selector, releasableAt)
        );
        escrow.claimAfterTimeout(id);
    }

    function test_timeout_revertsWithoutASubmission() public {
        vm.warp(block.timestamp + 365 days);
        vm.prank(consultant);
        vm.expectRevert(_wrongMilestone(0, MilestoneEscrow.MilestoneStatus.Pending));
        escrow.claimAfterTimeout(id);
    }

    function test_timeout_revertsForAnyoneButTheConsultant() public {
        _submit();
        vm.warp(block.timestamp + WINDOW);
        address[3] memory others = [client, arbiter, stranger];
        for (uint256 i; i < 3; ++i) {
            vm.prank(others[i]);
            vm.expectRevert(MilestoneEscrow.NotConsultant.selector);
            escrow.claimAfterTimeout(id);
        }
    }

    function test_timeout_eachMilestoneHasItsOwnWindow() public {
        _submit();
        vm.warp(block.timestamp + WINDOW);
        vm.prank(consultant);
        escrow.claimAfterTimeout(id);

        // The next milestone's window starts at its own submission, not at the first one's.
        _submit();
        vm.warp(block.timestamp + WINDOW - 1);
        vm.prank(consultant);
        vm.expectRevert();
        escrow.claimAfterTimeout(id);
    }

    function test_clientCanStillApproveAfterTheWindow() public {
        _submit();
        vm.warp(block.timestamp + 30 days);
        _approve();
        assertEq(escrow.withdrawable(usdc, consultant), M1);
    }

    function testFuzz_timeout_onlyAfterTheWindow(uint256 wait) public {
        wait = bound(wait, 0, 60 days);
        _submit();
        vm.warp(block.timestamp + wait);
        vm.prank(consultant);
        if (wait < WINDOW) vm.expectRevert();
        escrow.claimAfterTimeout(id);
    }

    // ---------- withdraw ----------

    function test_withdraw_sendsTheConsultantTheReleasedAmount() public {
        _submit();
        _approve();

        vm.expectEmit(address(escrow));
        emit Withdrawn(consultant, address(usdc), M1);
        vm.prank(consultant);
        escrow.withdraw(usdc);

        assertEq(usdc.balanceOf(consultant), M1);
        assertEq(usdc.balanceOf(address(escrow)), M2 + M3);
        assertEq(escrow.withdrawable(usdc, consultant), 0);
    }

    function test_withdraw_revertsWithNothingToWithdraw() public {
        vm.prank(consultant);
        vm.expectRevert(MilestoneEscrow.NothingToWithdraw.selector);
        escrow.withdraw(usdc);
    }

    function test_withdraw_revertsTwice() public {
        _submit();
        _approve();
        vm.startPrank(consultant);
        escrow.withdraw(usdc);
        vm.expectRevert(MilestoneEscrow.NothingToWithdraw.selector);
        escrow.withdraw(usdc);
        vm.stopPrank();
    }

    function test_withdraw_nobodyElseCanTakeTheConsultantsMoney() public {
        _submit();
        _approve();
        address[3] memory others = [client, arbiter, stranger];
        for (uint256 i; i < 3; ++i) {
            vm.prank(others[i]);
            vm.expectRevert(MilestoneEscrow.NothingToWithdraw.selector);
            escrow.withdraw(usdc);
        }
        assertEq(escrow.withdrawable(usdc, consultant), M1);
    }

    function test_withdraw_addsUpAcrossAgreements() public {
        uint256 other = _createFunded(_amounts());
        _submit();
        _approve();
        vm.prank(consultant);
        escrow.submitMilestone(other);
        vm.prank(client);
        escrow.approveMilestone(other);

        vm.prank(consultant);
        escrow.withdraw(usdc);
        assertEq(usdc.balanceOf(consultant), 2 * M1);
        assertEq(usdc.balanceOf(address(escrow)), 2 * TOTAL - 2 * M1);
    }

    // ---------- the whole flow ----------

    /// Any mix of approvals and timeouts pays the consultant exactly the total, once, and the
    /// escrow ends empty.
    function testFuzz_fullFlow_paysExactlyTheTotal(uint256[10] memory raw, uint8 n, uint256 mix)
        public
    {
        uint256 count = bound(n, 2, 10);
        uint256[] memory amounts = new uint256[](count);
        uint256 total;
        for (uint256 i; i < count; ++i) {
            amounts[i] = bound(raw[i], 1, 1e15);
            total += amounts[i];
        }
        usdc.mint(client, total);
        uint256 flow = _createFunded(amounts);
        uint256 before = usdc.balanceOf(address(escrow));

        for (uint256 i; i < count; ++i) {
            vm.prank(consultant);
            escrow.submitMilestone(flow);
            if ((mix >> i) & 1 == 0) {
                vm.prank(client);
                escrow.approveMilestone(flow);
            } else {
                vm.warp(block.timestamp + WINDOW);
                vm.prank(consultant);
                escrow.claimAfterTimeout(flow);
            }
            assertEq(escrow.currentMilestone(flow), i + 1);
        }

        (,,,, MilestoneEscrow.Status s,) = escrow.getAgreement(flow);
        assertEq(uint256(s), uint256(MilestoneEscrow.Status.Completed));
        assertEq(escrow.withdrawable(usdc, consultant), total);

        vm.prank(consultant);
        escrow.withdraw(usdc);
        assertEq(usdc.balanceOf(consultant), total);
        assertEq(usdc.balanceOf(address(escrow)), before - total);
        assertEq(escrow.heldAmount(flow), 0);
    }
}
