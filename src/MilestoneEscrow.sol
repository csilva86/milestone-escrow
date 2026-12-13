// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @title Milestone Escrow
/// @notice Holds a consulting project's payment and releases it milestone by milestone.
/// @dev Testnet only, not audited. One contract holds many agreements; each agreement has three
///      fixed roles (client, consultant, arbiter) set at creation. No owner has power over funds,
///      and the contract is not upgradeable.
///      M1 covers the agreement's life before the milestones: create, accept, fund, cancel.
contract MilestoneEscrow is ReentrancyGuard {
    using SafeERC20 for IERC20;

    enum Status {
        None,
        Created,
        Accepted,
        Funded,
        Completed,
        Cancelled
    }

    struct Agreement {
        address client;
        address consultant;
        address arbiter;
        IERC20 token;
        Status status;
        uint256 total;
        uint256[] amounts;
    }

    uint256 public constant MIN_MILESTONES = 2;
    uint256 public constant MAX_MILESTONES = 10;

    /// @notice Id the next agreement will get. Ids start at 1, so 0 never names an agreement.
    uint256 public nextAgreementId = 1;

    mapping(uint256 id => Agreement) private _agreements;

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

    error ZeroAddress();
    error SameParty();
    error MilestoneCountOutOfRange(uint256 count);
    error ZeroMilestoneAmount(uint256 index);
    error NotClient();
    error NotConsultant();
    error WrongStatus(Status current);
    error TransferAmountMismatch(uint256 expected, uint256 received);

    /// @notice Creates an agreement. The caller is the client.
    /// @param consultant Who does the work and receives the released milestones.
    /// @param arbiter Who rules on disputed milestones. Never receives funds.
    /// @param token ERC-20 the agreement is paid in.
    /// @param amounts Amount of each milestone, in order. Their sum is the deposit.
    /// @return id The new agreement's id.
    function createAgreement(
        address consultant,
        address arbiter,
        IERC20 token,
        uint256[] calldata amounts
    ) external returns (uint256 id) {
        if (consultant == address(0) || arbiter == address(0) || address(token) == address(0)) {
            revert ZeroAddress();
        }
        if (consultant == msg.sender || arbiter == msg.sender || arbiter == consultant) {
            revert SameParty();
        }
        uint256 count = amounts.length;
        if (count < MIN_MILESTONES || count > MAX_MILESTONES) {
            revert MilestoneCountOutOfRange(count);
        }
        uint256 total;
        for (uint256 i; i < count; ++i) {
            if (amounts[i] == 0) revert ZeroMilestoneAmount(i);
            total += amounts[i];
        }

        id = nextAgreementId++;
        Agreement storage a = _agreements[id];
        a.client = msg.sender;
        a.consultant = consultant;
        a.arbiter = arbiter;
        a.token = token;
        a.status = Status.Created;
        a.total = total;
        a.amounts = amounts;

        emit AgreementCreated(id, msg.sender, consultant, arbiter, address(token), total, count);
    }

    /// @notice The consultant accepts the agreement's terms.
    function accept(uint256 id) external {
        Agreement storage a = _agreements[id];
        if (msg.sender != a.consultant) revert NotConsultant();
        if (a.status != Status.Created) revert WrongStatus(a.status);

        a.status = Status.Accepted;
        emit AgreementAccepted(id);
    }

    /// @notice The client deposits the whole amount. Needs an allowance of `total` for this
    ///         contract. Tokens that take a fee on transfer are refused.
    function fund(uint256 id) external nonReentrant {
        Agreement storage a = _agreements[id];
        if (msg.sender != a.client) revert NotClient();
        if (a.status != Status.Accepted) revert WrongStatus(a.status);

        // Effects before the interaction (checks-effects-interactions).
        a.status = Status.Funded;
        uint256 total = a.total;

        IERC20 token = a.token;
        uint256 before = token.balanceOf(address(this));
        token.safeTransferFrom(msg.sender, address(this), total);
        uint256 received = token.balanceOf(address(this)) - before;
        if (received != total) revert TransferAmountMismatch(total, received);

        emit AgreementFunded(id, total);
    }

    /// @notice The client cancels the agreement. Only before the deposit: once funded, money
    ///         leaves only through milestones.
    function cancel(uint256 id) external {
        Agreement storage a = _agreements[id];
        if (msg.sender != a.client) revert NotClient();
        if (a.status != Status.Created && a.status != Status.Accepted) {
            revert WrongStatus(a.status);
        }

        a.status = Status.Cancelled;
        emit AgreementCancelled(id);
    }

    /// @notice An agreement's roles, token, status and total.
    function getAgreement(uint256 id)
        external
        view
        returns (
            address client,
            address consultant,
            address arbiter,
            IERC20 token,
            Status status,
            uint256 total
        )
    {
        Agreement storage a = _agreements[id];
        return (a.client, a.consultant, a.arbiter, a.token, a.status, a.total);
    }

    /// @notice The amount of each milestone, in order.
    function milestoneAmounts(uint256 id) external view returns (uint256[] memory) {
        return _agreements[id].amounts;
    }
}
