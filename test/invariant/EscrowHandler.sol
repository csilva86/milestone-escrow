// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "forge-std/Test.sol";
import {MilestoneEscrow} from "../../src/MilestoneEscrow.sol";
import {MockUSDC} from "../../src/test/MockUSDC.sol";

/// @notice Drives the escrow with random, valid-looking calls from a fixed cast of actors, for the
///         invariant tests. Calls that the contract refuses are fine: the invariants must hold
///         whatever happens. Ghost variables record what money went in and out.
contract EscrowHandler is Test {
    MilestoneEscrow public immutable escrow;
    MockUSDC public immutable usdc;

    address[] public clients;
    address[] public consultants;
    address[] public arbiters;
    address public immutable stranger = makeAddr("stranger");

    uint256[] public ids;

    uint256 public ghostDeposited;
    uint256 public ghostWithdrawn;
    mapping(string => uint256) public calls;

    constructor(MilestoneEscrow escrow_, MockUSDC usdc_) {
        escrow = escrow_;
        usdc = usdc_;
        for (uint256 i; i < 3; ++i) {
            clients.push(makeAddr(string.concat("client", vm.toString(i))));
            consultants.push(makeAddr(string.concat("consultant", vm.toString(i))));
            arbiters.push(makeAddr(string.concat("arbiter", vm.toString(i))));
        }
    }

    // ---------- views for the invariant tests ----------

    function idCount() external view returns (uint256) {
        return ids.length;
    }

    function actors() external view returns (address[] memory all) {
        all = new address[](10);
        for (uint256 i; i < 3; ++i) {
            all[i] = clients[i];
            all[3 + i] = consultants[i];
            all[6 + i] = arbiters[i];
        }
        all[9] = stranger;
    }

    function arbiterCount() external view returns (uint256) {
        return arbiters.length;
    }

    // ---------- actions ----------

    /// At most 6 agreements, so the other actions concentrate on them and reach later stages.
    function createAndFund(uint256 seed, uint256 count, uint256 amountSeed, bool fundIt) external {
        if (ids.length >= 6) return;
        address client = clients[seed % 3];
        address consultant = consultants[(seed >> 8) % 3];
        address arbiter = arbiters[(seed >> 16) % 3];
        count = bound(count, 2, 10);
        uint256[] memory amounts = new uint256[](count);
        uint256 total;
        for (uint256 i; i < count; ++i) {
            amounts[i] = bound(uint256(keccak256(abi.encode(amountSeed, i))), 1, 1e12);
            total += amounts[i];
        }

        vm.prank(client);
        uint256 id = escrow.createAgreement(consultant, arbiter, usdc, amounts);
        ids.push(id);
        calls["create"]++;
        vm.prank(consultant);
        escrow.accept(id);
        if (!fundIt) return;

        usdc.mint(client, total);
        vm.startPrank(client);
        usdc.approve(address(escrow), total);
        escrow.fund(id);
        vm.stopPrank();
        ghostDeposited += total;
        calls["fund"]++;
    }

    function fundLater(uint256 pick) external {
        if (ids.length == 0) return;
        uint256 id = ids[pick % ids.length];
        (address client,,,, MilestoneEscrow.Status s, uint256 total) = escrow.getAgreement(id);
        if (s != MilestoneEscrow.Status.Accepted) return;
        usdc.mint(client, total);
        vm.startPrank(client);
        usdc.approve(address(escrow), total);
        escrow.fund(id);
        vm.stopPrank();
        ghostDeposited += total;
        calls["fund"]++;
    }

    function cancel(uint256 pick) external {
        if (ids.length == 0) return;
        uint256 id = ids[pick % ids.length];
        (address client,,,,,) = escrow.getAgreement(id);
        vm.prank(client);
        try escrow.cancel(id) {
            calls["cancel"]++;
        } catch {}
    }

    function submit(uint256 pick) external {
        if (ids.length == 0) return;
        uint256 id = ids[pick % ids.length];
        (, address consultant,,,,) = escrow.getAgreement(id);
        vm.prank(consultant);
        try escrow.submitMilestone(id) {
            calls["submit"]++;
        } catch {}
    }

    function approve(uint256 pick) external {
        if (ids.length == 0) return;
        uint256 id = ids[pick % ids.length];
        (address client,,,,,) = escrow.getAgreement(id);
        vm.prank(client);
        try escrow.approveMilestone(id) {
            calls["approve"]++;
        } catch {}
    }

    function claimAfterTimeout(uint256 pick) external {
        if (ids.length == 0) return;
        uint256 id = ids[pick % ids.length];
        (, address consultant,,,,) = escrow.getAgreement(id);
        vm.prank(consultant);
        try escrow.claimAfterTimeout(id) {
            calls["timeout"]++;
        } catch {}
    }

    function dispute(uint256 pick) external {
        if (ids.length == 0) return;
        uint256 id = ids[pick % ids.length];
        (address client,,,,,) = escrow.getAgreement(id);
        vm.prank(client);
        try escrow.disputeMilestone(id) {
            calls["dispute"]++;
        } catch {}
    }

    function rule(uint256 pick, bool payConsultant) external {
        if (ids.length == 0) return;
        uint256 id = ids[pick % ids.length];
        (,, address arbiter,,,) = escrow.getAgreement(id);
        vm.prank(arbiter);
        try escrow.resolveDispute(id, payConsultant) {
            calls["rule"]++;
        } catch {}
    }

    function refundAfterRulingWindow(uint256 pick) external {
        if (ids.length == 0) return;
        uint256 id = ids[pick % ids.length];
        vm.prank(stranger);
        try escrow.refundAfterRulingWindow(id) {
            calls["rulingTimeout"]++;
        } catch {}
    }

    function withdraw(uint256 who) external {
        address[] memory all = this.actors();
        address account = all[who % all.length];
        uint256 due = escrow.withdrawable(usdc, account);
        vm.prank(account);
        try escrow.withdraw(usdc) {
            ghostWithdrawn += due;
            calls["withdraw"]++;
        } catch {}
    }

    /// Someone outside the agreement tries every role's function; it must always fail.
    function strangerTries(uint256 pick, uint8 which) external {
        if (ids.length == 0) return;
        uint256 id = ids[pick % ids.length];
        vm.startPrank(stranger);
        bool ok;
        if (which % 6 == 0) {
            (ok,) = address(escrow).call(abi.encodeCall(escrow.approveMilestone, (id)));
        } else if (which % 6 == 1) {
            (ok,) = address(escrow).call(abi.encodeCall(escrow.submitMilestone, (id)));
        } else if (which % 6 == 2) {
            (ok,) = address(escrow).call(abi.encodeCall(escrow.disputeMilestone, (id)));
        } else if (which % 6 == 3) {
            (ok,) = address(escrow).call(abi.encodeCall(escrow.resolveDispute, (id, true)));
        } else if (which % 6 == 4) {
            (ok,) = address(escrow).call(abi.encodeCall(escrow.claimAfterTimeout, (id)));
        } else {
            (ok,) = address(escrow).call(abi.encodeCall(escrow.fund, (id)));
        }
        vm.stopPrank();
        if (ok) calls["strangerSucceeded"]++;
    }

    /// Mostly short steps (inside the 24-hour and 14-day windows), sometimes long ones (past them).
    function warp(uint256 secondsAhead) external {
        uint256 step = secondsAhead % 4 == 0
            ? bound(secondsAhead, 13 days, 20 days)
            : bound(secondsAhead, 1 hours, 2 days);
        vm.warp(block.timestamp + step);
        calls["warp"]++;
    }
}
