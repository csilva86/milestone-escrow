// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice A contract wallet that plays one role (client, consultant or arbiter) in the demo, so
///         one deployer key can run a whole agreement with three distinct addresses. Only its
///         owner can make it call anything. Demo only: holds no value beyond test tokens.
contract DemoActor {
    address public immutable owner;

    error NotOwner();
    error CallFailed(bytes reason);

    constructor(address owner_) {
        owner = owner_;
    }

    function exec(address target, bytes calldata data) external returns (bytes memory result) {
        if (msg.sender != owner) revert NotOwner();
        bool ok;
        (ok, result) = target.call(data);
        if (!ok) revert CallFailed(result);
    }
}
