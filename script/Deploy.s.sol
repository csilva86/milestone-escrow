// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Script} from "forge-std/Script.sol";
import {MilestoneEscrow} from "../src/MilestoneEscrow.sol";
import {MockUSDC} from "../src/test/MockUSDC.sol";

/// @notice Deploys the escrow and the test stablecoin. Runs only on Sepolia or a local node
///         (guardrail 1), and only from the GitHub deploy workflow, after approval (guardrail 3).
contract Deploy is Script {
    uint256 internal constant SEPOLIA = 11_155_111;
    uint256 internal constant LOCAL = 31_337;

    error WrongChain(uint256 chainId);

    function run() external returns (MilestoneEscrow escrow, MockUSDC usdc) {
        if (block.chainid != SEPOLIA && block.chainid != LOCAL) revert WrongChain(block.chainid);
        vm.startBroadcast();
        escrow = new MilestoneEscrow();
        usdc = new MockUSDC();
        vm.stopBroadcast();
    }
}
