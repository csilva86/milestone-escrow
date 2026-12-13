// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {MilestoneEscrow} from "../src/MilestoneEscrow.sol";
import {MockUSDC} from "../src/test/MockUSDC.sol";
import {FeeOnTransferToken} from "./mocks/FeeOnTransferToken.sol";

/// M1: an agreement's life before the milestones - create, accept, fund, cancel.
contract MilestoneEscrowAgreementTest is Test {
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

    event AgreementCreated(
        uint256 indexed id,
        address indexed client,
        address indexed consultant,
        address arbiter,
        address token,
        uint256 total,
        uint256 milestoneCount
    );
    event AgreementAccepted(uint256 indexed id);
    event AgreementFunded(uint256 indexed id, uint256 amount);
    event AgreementCancelled(uint256 indexed id);

    function setUp() public {
        escrow = new MilestoneEscrow();
        usdc = new MockUSDC();
        usdc.mint(client, 1_000_000e6);
        vm.prank(client);
        usdc.approve(address(escrow), type(uint256).max);
    }

    // ---------- helpers ----------

    function _amounts() internal pure returns (uint256[] memory a) {
        a = new uint256[](3);
        a[0] = M1;
        a[1] = M2;
        a[2] = M3;
    }

    function _create() internal returns (uint256 id) {
        vm.prank(client);
        id = escrow.createAgreement(consultant, arbiter, usdc, _amounts());
    }

    function _createAccepted() internal returns (uint256 id) {
        id = _create();
        vm.prank(consultant);
        escrow.accept(id);
    }

    function _createFunded() internal returns (uint256 id) {
        id = _createAccepted();
        vm.prank(client);
        escrow.fund(id);
    }

    function _status(uint256 id) internal view returns (MilestoneEscrow.Status s) {
        (,,,, s,) = escrow.getAgreement(id);
    }

    // ---------- create ----------

    function test_create_storesTheTerms() public {
        uint256 id = _create();

        (
            address c,
            address k,
            address arb,
            IERC20 token,
            MilestoneEscrow.Status status,
            uint256 total
        ) = escrow.getAgreement(id);
        assertEq(c, client);
        assertEq(k, consultant);
        assertEq(arb, arbiter);
        assertEq(address(token), address(usdc));
        assertEq(uint256(status), uint256(MilestoneEscrow.Status.Created));
        assertEq(total, TOTAL);
        assertEq(escrow.milestoneAmounts(id), _amounts());
    }

    function test_create_emitsAgreementCreated() public {
        vm.expectEmit(address(escrow));
        emit AgreementCreated(1, client, consultant, arbiter, address(usdc), TOTAL, 3);
        _create();
    }

    function test_create_idsStartAtOneAndIncrease() public {
        assertEq(_create(), 1);
        assertEq(_create(), 2);
        assertEq(escrow.nextAgreementId(), 3);
    }

    function test_create_movesNoMoney() public {
        _create();
        assertEq(usdc.balanceOf(address(escrow)), 0);
    }

    function test_create_revertsOnZeroConsultant() public {
        vm.prank(client);
        vm.expectRevert(MilestoneEscrow.ZeroAddress.selector);
        escrow.createAgreement(address(0), arbiter, usdc, _amounts());
    }

    function test_create_revertsOnZeroArbiter() public {
        vm.prank(client);
        vm.expectRevert(MilestoneEscrow.ZeroAddress.selector);
        escrow.createAgreement(consultant, address(0), usdc, _amounts());
    }

    function test_create_revertsOnZeroToken() public {
        vm.prank(client);
        vm.expectRevert(MilestoneEscrow.ZeroAddress.selector);
        escrow.createAgreement(consultant, arbiter, IERC20(address(0)), _amounts());
    }

    function test_create_revertsWhenClientIsConsultant() public {
        vm.prank(client);
        vm.expectRevert(MilestoneEscrow.SameParty.selector);
        escrow.createAgreement(client, arbiter, usdc, _amounts());
    }

    function test_create_revertsWhenClientIsArbiter() public {
        vm.prank(client);
        vm.expectRevert(MilestoneEscrow.SameParty.selector);
        escrow.createAgreement(consultant, client, usdc, _amounts());
    }

    function test_create_revertsWhenConsultantIsArbiter() public {
        vm.prank(client);
        vm.expectRevert(MilestoneEscrow.SameParty.selector);
        escrow.createAgreement(consultant, consultant, usdc, _amounts());
    }

    function test_create_revertsWithOneMilestone() public {
        uint256[] memory one = new uint256[](1);
        one[0] = TOTAL;
        vm.prank(client);
        vm.expectRevert(
            abi.encodeWithSelector(MilestoneEscrow.MilestoneCountOutOfRange.selector, 1)
        );
        escrow.createAgreement(consultant, arbiter, usdc, one);
    }

    function test_create_revertsWithElevenMilestones() public {
        uint256[] memory many = new uint256[](11);
        for (uint256 i; i < 11; ++i) {
            many[i] = 1e6;
        }
        vm.prank(client);
        vm.expectRevert(
            abi.encodeWithSelector(MilestoneEscrow.MilestoneCountOutOfRange.selector, 11)
        );
        escrow.createAgreement(consultant, arbiter, usdc, many);
    }

    function test_create_acceptsTwoAndTenMilestones() public {
        uint256[] memory two = new uint256[](2);
        uint256[] memory ten = new uint256[](10);
        for (uint256 i; i < 10; ++i) {
            ten[i] = 1e6;
            if (i < 2) two[i] = 1e6;
        }
        vm.startPrank(client);
        escrow.createAgreement(consultant, arbiter, usdc, two);
        escrow.createAgreement(consultant, arbiter, usdc, ten);
        vm.stopPrank();
    }

    function test_create_revertsOnZeroMilestoneAmount() public {
        uint256[] memory a = _amounts();
        a[1] = 0;
        vm.prank(client);
        vm.expectRevert(abi.encodeWithSelector(MilestoneEscrow.ZeroMilestoneAmount.selector, 1));
        escrow.createAgreement(consultant, arbiter, usdc, a);
    }

    function testFuzz_create_totalIsTheSumOfTheMilestones(uint256[10] memory raw, uint8 n) public {
        uint256 count = bound(n, 2, 10);
        uint256[] memory a = new uint256[](count);
        uint256 expected;
        for (uint256 i; i < count; ++i) {
            a[i] = bound(raw[i], 1, 1e30);
            expected += a[i];
        }
        vm.prank(client);
        uint256 id = escrow.createAgreement(consultant, arbiter, usdc, a);
        (,,,,, uint256 total) = escrow.getAgreement(id);
        assertEq(total, expected);
        assertEq(escrow.milestoneAmounts(id), a);
    }

    // ---------- accept ----------

    function test_accept_byTheConsultant() public {
        uint256 id = _create();
        vm.expectEmit(address(escrow));
        emit AgreementAccepted(id);
        vm.prank(consultant);
        escrow.accept(id);
        assertEq(uint256(_status(id)), uint256(MilestoneEscrow.Status.Accepted));
    }

    function test_accept_revertsForAnyoneElse() public {
        uint256 id = _create();
        address[3] memory others = [client, arbiter, stranger];
        for (uint256 i; i < 3; ++i) {
            vm.prank(others[i]);
            vm.expectRevert(MilestoneEscrow.NotConsultant.selector);
            escrow.accept(id);
        }
    }

    function test_accept_revertsTwice() public {
        uint256 id = _createAccepted();
        vm.prank(consultant);
        vm.expectRevert(
            abi.encodeWithSelector(
                MilestoneEscrow.WrongStatus.selector, MilestoneEscrow.Status.Accepted
            )
        );
        escrow.accept(id);
    }

    function test_accept_revertsAfterCancel() public {
        uint256 id = _create();
        vm.prank(client);
        escrow.cancel(id);
        vm.prank(consultant);
        vm.expectRevert(
            abi.encodeWithSelector(
                MilestoneEscrow.WrongStatus.selector, MilestoneEscrow.Status.Cancelled
            )
        );
        escrow.accept(id);
    }

    function test_accept_revertsForAnAgreementThatDoesNotExist() public {
        vm.prank(consultant);
        vm.expectRevert(MilestoneEscrow.NotConsultant.selector);
        escrow.accept(42);
    }

    // ---------- fund ----------

    function test_fund_pullsTheWholeAmount() public {
        uint256 id = _createAccepted();
        uint256 before = usdc.balanceOf(client);

        vm.expectEmit(address(escrow));
        emit AgreementFunded(id, TOTAL);
        vm.prank(client);
        escrow.fund(id);

        assertEq(usdc.balanceOf(address(escrow)), TOTAL);
        assertEq(usdc.balanceOf(client), before - TOTAL);
        assertEq(uint256(_status(id)), uint256(MilestoneEscrow.Status.Funded));
    }

    function test_fund_revertsBeforeTheConsultantAccepts() public {
        uint256 id = _create();
        vm.prank(client);
        vm.expectRevert(
            abi.encodeWithSelector(
                MilestoneEscrow.WrongStatus.selector, MilestoneEscrow.Status.Created
            )
        );
        escrow.fund(id);
    }

    function test_fund_revertsTwice() public {
        uint256 id = _createFunded();
        vm.prank(client);
        vm.expectRevert(
            abi.encodeWithSelector(
                MilestoneEscrow.WrongStatus.selector, MilestoneEscrow.Status.Funded
            )
        );
        escrow.fund(id);
    }

    function test_fund_revertsForAnyoneButTheClient() public {
        uint256 id = _createAccepted();
        address[3] memory others = [consultant, arbiter, stranger];
        for (uint256 i; i < 3; ++i) {
            vm.prank(others[i]);
            vm.expectRevert(MilestoneEscrow.NotClient.selector);
            escrow.fund(id);
        }
    }

    function test_fund_revertsWithoutEnoughAllowance() public {
        uint256 id = _createAccepted();
        vm.startPrank(client);
        usdc.approve(address(escrow), TOTAL - 1);
        vm.expectRevert(
            abi.encodeWithSelector(
                IERC20Errors.ERC20InsufficientAllowance.selector, address(escrow), TOTAL - 1, TOTAL
            )
        );
        escrow.fund(id);
        vm.stopPrank();
        assertEq(uint256(_status(id)), uint256(MilestoneEscrow.Status.Accepted));
    }

    function test_fund_refusesAFeeOnTransferToken() public {
        FeeOnTransferToken fee = new FeeOnTransferToken();
        fee.mint(client, TOTAL);
        vm.startPrank(client);
        fee.approve(address(escrow), TOTAL);
        uint256 id = escrow.createAgreement(consultant, arbiter, fee, _amounts());
        vm.stopPrank();
        vm.prank(consultant);
        escrow.accept(id);

        vm.prank(client);
        vm.expectRevert(
            abi.encodeWithSelector(
                MilestoneEscrow.TransferAmountMismatch.selector, TOTAL, TOTAL - TOTAL / 100
            )
        );
        escrow.fund(id);
    }

    function test_fund_keepsAgreementsApart() public {
        uint256 a = _createFunded();
        uint256 b = _createFunded();
        assertTrue(a != b);
        assertEq(usdc.balanceOf(address(escrow)), 2 * TOTAL);
    }

    // ---------- cancel ----------

    function test_cancel_beforeAcceptance() public {
        uint256 id = _create();
        vm.expectEmit(address(escrow));
        emit AgreementCancelled(id);
        vm.prank(client);
        escrow.cancel(id);
        assertEq(uint256(_status(id)), uint256(MilestoneEscrow.Status.Cancelled));
    }

    function test_cancel_afterAcceptanceBeforeTheDeposit() public {
        uint256 id = _createAccepted();
        vm.prank(client);
        escrow.cancel(id);
        assertEq(uint256(_status(id)), uint256(MilestoneEscrow.Status.Cancelled));
    }

    function test_cancel_revertsAfterTheDeposit() public {
        uint256 id = _createFunded();
        vm.prank(client);
        vm.expectRevert(
            abi.encodeWithSelector(
                MilestoneEscrow.WrongStatus.selector, MilestoneEscrow.Status.Funded
            )
        );
        escrow.cancel(id);
        assertEq(usdc.balanceOf(address(escrow)), TOTAL);
    }

    function test_cancel_revertsTwice() public {
        uint256 id = _create();
        vm.startPrank(client);
        escrow.cancel(id);
        vm.expectRevert(
            abi.encodeWithSelector(
                MilestoneEscrow.WrongStatus.selector, MilestoneEscrow.Status.Cancelled
            )
        );
        escrow.cancel(id);
        vm.stopPrank();
    }

    function test_cancel_revertsForAnyoneButTheClient() public {
        uint256 id = _create();
        address[3] memory others = [consultant, arbiter, stranger];
        for (uint256 i; i < 3; ++i) {
            vm.prank(others[i]);
            vm.expectRevert(MilestoneEscrow.NotClient.selector);
            escrow.cancel(id);
        }
    }

    function test_cancelledAgreementCannotBeFunded() public {
        uint256 id = _createAccepted();
        vm.startPrank(client);
        escrow.cancel(id);
        vm.expectRevert(
            abi.encodeWithSelector(
                MilestoneEscrow.WrongStatus.selector, MilestoneEscrow.Status.Cancelled
            )
        );
        escrow.fund(id);
        vm.stopPrank();
    }
}
