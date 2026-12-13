// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Script, console} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MilestoneEscrow} from "../src/MilestoneEscrow.sol";
import {MockUSDC} from "../src/test/MockUSDC.sol";
import {DemoActor} from "./DemoActor.sol";

/// @notice Runs one whole agreement on the deployed escrow, so every step is a transaction anyone
///         can inspect on Etherscan: create, accept, fund, milestone 1 submitted and approved,
///         milestone 2 submitted, disputed and refunded by the arbiter, both parties withdraw.
///         Sepolia or a local node only. Reads the two addresses from ESCROW_ADDRESS and
///         USDC_ADDRESS (set by the deploy workflow).
contract Demo is Script {
    uint256 internal constant SEPOLIA = 11_155_111;
    uint256 internal constant LOCAL = 31_337;
    uint256 internal constant MILESTONE_1 = 3_000e6;
    uint256 internal constant MILESTONE_2 = 2_000e6;

    error WrongChain(uint256 chainId);

    struct Cast {
        DemoActor client;
        DemoActor consultant;
        DemoActor arbiter;
    }

    function run() external returns (uint256 id) {
        id = runWith(
            MilestoneEscrow(vm.envAddress("ESCROW_ADDRESS")),
            MockUSDC(vm.envAddress("USDC_ADDRESS"))
        );
    }

    function runWith(MilestoneEscrow escrow, MockUSDC usdc) public returns (uint256 id) {
        if (block.chainid != SEPOLIA && block.chainid != LOCAL) revert WrongChain(block.chainid);
        vm.startBroadcast();
        (, address me,) = vm.readCallers();
        Cast memory c = Cast(new DemoActor(me), new DemoActor(me), new DemoActor(me));

        uint256[] memory amounts = new uint256[](2);
        amounts[0] = MILESTONE_1;
        amounts[1] = MILESTONE_2;
        uint256 total = MILESTONE_1 + MILESTONE_2;
        usdc.mint(address(c.client), total);

        bytes memory created = c.client
            .exec(
                address(escrow),
                abi.encodeCall(
                    escrow.createAgreement,
                    (address(c.consultant), address(c.arbiter), IERC20(address(usdc)), amounts)
                )
            );
        id = abi.decode(created, (uint256));
        c.consultant.exec(address(escrow), abi.encodeCall(escrow.accept, (id)));
        c.client.exec(address(usdc), abi.encodeCall(usdc.approve, (address(escrow), total)));
        c.client.exec(address(escrow), abi.encodeCall(escrow.fund, (id)));

        // Milestone 1: submitted and approved.
        c.consultant.exec(address(escrow), abi.encodeCall(escrow.submitMilestone, (id)));
        c.client.exec(address(escrow), abi.encodeCall(escrow.approveMilestone, (id)));

        // Milestone 2: submitted, disputed, and the arbiter refunds the client.
        c.consultant.exec(address(escrow), abi.encodeCall(escrow.submitMilestone, (id)));
        c.client.exec(address(escrow), abi.encodeCall(escrow.disputeMilestone, (id)));
        c.arbiter.exec(address(escrow), abi.encodeCall(escrow.resolveDispute, (id, false)));

        // Pull payments: each party withdraws its own balance.
        c.consultant.exec(address(escrow), abi.encodeCall(escrow.withdraw, (IERC20(address(usdc)))));
        c.client.exec(address(escrow), abi.encodeCall(escrow.withdraw, (IERC20(address(usdc)))));
        vm.stopBroadcast();

        console.log("agreement", id);
        console.log("client", address(c.client));
        console.log("consultant", address(c.consultant));
        console.log("arbiter", address(c.arbiter));
    }
}
