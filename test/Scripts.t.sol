// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "forge-std/Test.sol";
import {MilestoneEscrow} from "../src/MilestoneEscrow.sol";
import {MockUSDC} from "../src/test/MockUSDC.sol";
import {Deploy} from "../script/Deploy.s.sol";
import {Demo} from "../script/Demo.s.sol";
import {DemoActor} from "../script/DemoActor.sol";

/// M5: the deploy and demo scripts do what the workflow expects, and refuse any chain but
/// Sepolia or a local node (guardrail 1).
contract ScriptsTest is Test {
    function test_deploy_onALocalNode() public {
        (MilestoneEscrow escrow, MockUSDC usdc) = new Deploy().run();
        assertEq(escrow.nextAgreementId(), 1);
        assertEq(usdc.decimals(), 6);
    }

    function test_deploy_onSepolia() public {
        vm.chainId(11_155_111);
        (MilestoneEscrow escrow,) = new Deploy().run();
        assertGt(address(escrow).code.length, 0);
    }

    function test_deploy_refusesMainnet() public {
        Deploy deploy = new Deploy();
        vm.chainId(1);
        vm.expectRevert(abi.encodeWithSelector(Deploy.WrongChain.selector, 1));
        deploy.run();
    }

    function test_deploy_refusesAnyOtherChain() public {
        Deploy deploy = new Deploy();
        vm.chainId(137);
        vm.expectRevert(abi.encodeWithSelector(Deploy.WrongChain.selector, 137));
        deploy.run();
    }

    function test_demo_runsAWholeAgreement() public {
        (MilestoneEscrow escrow, MockUSDC usdc) = new Deploy().run();
        Demo demo = new Demo();
        uint256 id = demo.runWith(escrow, usdc);

        (
            address client,
            address consultant,
            address arbiter,,
            MilestoneEscrow.Status s,
            uint256 total
        ) = escrow.getAgreement(id);
        assertEq(uint256(s), uint256(MilestoneEscrow.Status.Completed));
        assertEq(total, 5_000e6);
        (, MilestoneEscrow.MilestoneStatus first,) = escrow.getMilestone(id, 0);
        (, MilestoneEscrow.MilestoneStatus second,) = escrow.getMilestone(id, 1);
        assertEq(uint256(first), uint256(MilestoneEscrow.MilestoneStatus.Released));
        assertEq(uint256(second), uint256(MilestoneEscrow.MilestoneStatus.Refunded));
        assertEq(usdc.balanceOf(consultant), 3_000e6);
        assertEq(usdc.balanceOf(client), 2_000e6);
        assertEq(usdc.balanceOf(arbiter), 0);
        assertEq(usdc.balanceOf(address(escrow)), 0);
    }

    function test_demo_refusesMainnet() public {
        (MilestoneEscrow escrow, MockUSDC usdc) = new Deploy().run();
        Demo demo = new Demo();
        vm.chainId(1);
        vm.expectRevert(abi.encodeWithSelector(Demo.WrongChain.selector, 1));
        demo.runWith(escrow, usdc);
    }

    function test_demoActor_onlyItsOwnerCanUseIt() public {
        DemoActor actor = new DemoActor(address(this));
        vm.prank(makeAddr("someoneElse"));
        vm.expectRevert(DemoActor.NotOwner.selector);
        actor.exec(address(0), "");
    }

    function test_demoActor_bubblesUpAFailedCall() public {
        MilestoneEscrow escrow = new MilestoneEscrow();
        DemoActor actor = new DemoActor(address(this));
        vm.expectRevert(
            abi.encodeWithSelector(
                DemoActor.CallFailed.selector,
                abi.encodeWithSelector(MilestoneEscrow.NotConsultant.selector)
            )
        );
        actor.exec(address(escrow), abi.encodeCall(escrow.accept, (1)));
    }
}
