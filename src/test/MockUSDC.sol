// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @title Mock USD Coin
/// @notice TEST TOKEN, NO VALUE. A stablecoin stand-in with 6 decimals, like USDC, for tests and
///         the Sepolia demo. Anyone can mint.
contract MockUSDC is ERC20 {
    constructor() ERC20("Mock USD Coin (test, no value)", "mUSDC") {}

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}
