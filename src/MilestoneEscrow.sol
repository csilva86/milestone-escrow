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
///      M1: create, accept, fund, cancel. M2: milestones in order - submit, approve, release
///      after the response window, and pull payments (each party withdraws its own balance).
///      M3: disputes - the client disputes a submitted milestone within the response window, and
///      the arbiter rules within 24 hours: pay the consultant or refund the client. If the arbiter
///      misses the deadline, anyone can trigger the default: the client is refunded. The arbiter
///      never holds funds.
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

    enum MilestoneStatus {
        Pending,
        Submitted,
        Released,
        Disputed,
        Refunded
    }

    enum ReleaseReason {
        Approved,
        ResponseWindowExpired,
        ArbiterRuling
    }

    struct Milestone {
        uint256 amount;
        MilestoneStatus status;
        uint64 submittedAt;
        uint64 disputedAt;
    }

    struct Agreement {
        address client;
        address consultant;
        address arbiter;
        IERC20 token;
        Status status;
        uint256 total;
        uint256 current;
        Milestone[] milestones;
    }

    uint256 public constant MIN_MILESTONES = 2;
    uint256 public constant MAX_MILESTONES = 10;

    /// @notice How long the client has to answer a submitted milestone. After it, the consultant
    ///         may release the milestone alone.
    uint256 public constant RESPONSE_WINDOW = 14 days;

    /// @notice How long the arbiter has to rule on a disputed milestone. After it, anyone may
    ///         apply the default ruling: the milestone is refunded to the client.
    uint256 public constant RULING_WINDOW = 24 hours;

    /// @notice Id the next agreement will get. Ids start at 1, so 0 never names an agreement.
    uint256 public nextAgreementId = 1;

    mapping(uint256 id => Agreement) private _agreements;

    /// @notice Released money not yet withdrawn, per token and account.
    mapping(IERC20 token => mapping(address account => uint256)) public withdrawable;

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
    event AgreementCompleted(uint256 indexed id);
    event MilestoneSubmitted(uint256 indexed id, uint256 indexed index, uint256 respondBy);
    event MilestoneReleased(
        uint256 indexed id, uint256 indexed index, uint256 amount, ReleaseReason reason
    );
    event MilestoneDisputed(uint256 indexed id, uint256 indexed index, uint256 ruleBy);
    event MilestoneRefunded(uint256 indexed id, uint256 indexed index, uint256 amount);
    event DisputeResolved(uint256 indexed id, uint256 indexed index, bool paidConsultant);
    event RulingWindowExpired(uint256 indexed id, uint256 indexed index);
    event Withdrawn(address indexed account, address indexed token, uint256 amount);

    error ZeroAddress();
    error SameParty();
    error MilestoneCountOutOfRange(uint256 count);
    error ZeroMilestoneAmount(uint256 index);
    error NotClient();
    error NotConsultant();
    error NotArbiter();
    error WrongStatus(Status current);
    error WrongMilestoneStatus(uint256 index, MilestoneStatus current);
    error ResponseWindowOpen(uint256 releasableAt);
    error ResponseWindowClosed(uint256 closedAt);
    error RulingWindowOpen(uint256 expiresAt);
    error RulingWindowClosed(uint256 closedAt);
    error TransferAmountMismatch(uint256 expected, uint256 received);
    error NothingToWithdraw();

    // ---------------------------------------------------------------- agreement (M1)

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

        id = nextAgreementId++;
        Agreement storage a = _agreements[id];
        uint256 total = 0;
        for (uint256 i; i < count; ++i) {
            if (amounts[i] == 0) revert ZeroMilestoneAmount(i);
            total += amounts[i];
            a.milestones.push(Milestone(amounts[i], MilestoneStatus.Pending, 0, 0));
        }
        a.client = msg.sender;
        a.consultant = consultant;
        a.arbiter = arbiter;
        a.token = token;
        a.status = Status.Created;
        a.total = total;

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

    // ---------------------------------------------------------------- milestones (M2)

    /// @notice The consultant asks for the current milestone to be released. Milestones go in
    ///         order: only the first one not yet released can be submitted.
    function submitMilestone(uint256 id) external {
        Agreement storage a = _agreements[id];
        if (msg.sender != a.consultant) revert NotConsultant();
        Milestone storage m = _currentMilestone(a);
        if (m.status != MilestoneStatus.Pending) revert WrongMilestoneStatus(a.current, m.status);

        m.status = MilestoneStatus.Submitted;
        m.submittedAt = uint64(block.timestamp);
        emit MilestoneSubmitted(id, a.current, block.timestamp + RESPONSE_WINDOW);
    }

    /// @notice The client approves the submitted milestone, which credits the consultant.
    function approveMilestone(uint256 id) external {
        Agreement storage a = _agreements[id];
        if (msg.sender != a.client) revert NotClient();
        Milestone storage m = _currentMilestone(a);
        if (m.status != MilestoneStatus.Submitted) {
            revert WrongMilestoneStatus(a.current, m.status);
        }

        _release(id, a, m, ReleaseReason.Approved);
    }

    /// @notice The consultant releases a submitted milestone the client has not answered within
    ///         the response window.
    function claimAfterTimeout(uint256 id) external {
        Agreement storage a = _agreements[id];
        if (msg.sender != a.consultant) revert NotConsultant();
        Milestone storage m = _currentMilestone(a);
        if (m.status != MilestoneStatus.Submitted) {
            revert WrongMilestoneStatus(a.current, m.status);
        }
        uint256 releasableAt = uint256(m.submittedAt) + RESPONSE_WINDOW;
        // Windows last 24 hours or more; a block producer can shift the clock by seconds only.
        // slither-disable-next-line timestamp
        if (block.timestamp < releasableAt) revert ResponseWindowOpen(releasableAt);

        _release(id, a, m, ReleaseReason.ResponseWindowExpired);
    }

    // ---------------------------------------------------------------- disputes (M3)

    /// @notice The client disputes the submitted milestone. Only within the response window:
    ///         after it, the consultant's right to release the milestone stands.
    function disputeMilestone(uint256 id) external {
        Agreement storage a = _agreements[id];
        if (msg.sender != a.client) revert NotClient();
        Milestone storage m = _currentMilestone(a);
        if (m.status != MilestoneStatus.Submitted) {
            revert WrongMilestoneStatus(a.current, m.status);
        }
        uint256 closedAt = uint256(m.submittedAt) + RESPONSE_WINDOW;
        // Windows last 24 hours or more; a block producer can shift the clock by seconds only.
        // slither-disable-next-line timestamp
        if (block.timestamp >= closedAt) revert ResponseWindowClosed(closedAt);

        m.status = MilestoneStatus.Disputed;
        m.disputedAt = uint64(block.timestamp);
        emit MilestoneDisputed(id, a.current, block.timestamp + RULING_WINDOW);
    }

    /// @notice The arbiter rules on the disputed milestone, within 24 hours of the dispute: pay
    ///         the consultant, or refund the client. Either way the money is credited to that
    ///         party, never to the arbiter.
    function resolveDispute(uint256 id, bool payConsultant) external {
        Agreement storage a = _agreements[id];
        if (msg.sender != a.arbiter) revert NotArbiter();
        Milestone storage m = _currentMilestone(a);
        if (m.status != MilestoneStatus.Disputed) {
            revert WrongMilestoneStatus(a.current, m.status);
        }
        uint256 closedAt = uint256(m.disputedAt) + RULING_WINDOW;
        // Windows last 24 hours or more; a block producer can shift the clock by seconds only.
        // slither-disable-next-line timestamp
        if (block.timestamp >= closedAt) revert RulingWindowClosed(closedAt);

        emit DisputeResolved(id, a.current, payConsultant);
        if (payConsultant) {
            _release(id, a, m, ReleaseReason.ArbiterRuling);
        } else {
            _refund(id, a, m);
        }
    }

    /// @notice Applies the default ruling once the arbiter has missed the 24-hour deadline: the
    ///         disputed milestone is refunded to the client. Anyone may call it, so the agreement
    ///         never waits on a missing arbiter.
    function refundAfterRulingWindow(uint256 id) external {
        Agreement storage a = _agreements[id];
        Milestone storage m = _currentMilestone(a);
        if (m.status != MilestoneStatus.Disputed) {
            revert WrongMilestoneStatus(a.current, m.status);
        }
        uint256 expiresAt = uint256(m.disputedAt) + RULING_WINDOW;
        // Windows last 24 hours or more; a block producer can shift the clock by seconds only.
        // slither-disable-next-line timestamp
        if (block.timestamp < expiresAt) revert RulingWindowOpen(expiresAt);

        emit RulingWindowExpired(id, a.current);
        _refund(id, a, m);
    }

    /// @notice Sends the caller everything released to them in `token`.
    function withdraw(IERC20 token) external nonReentrant {
        uint256 amount = withdrawable[token][msg.sender];
        if (amount == 0) revert NothingToWithdraw();

        withdrawable[token][msg.sender] = 0;
        token.safeTransfer(msg.sender, amount);
        emit Withdrawn(msg.sender, address(token), amount);
    }

    // ---------------------------------------------------------------- views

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
    function milestoneAmounts(uint256 id) external view returns (uint256[] memory amounts) {
        Milestone[] storage ms = _agreements[id].milestones;
        amounts = new uint256[](ms.length);
        for (uint256 i; i < ms.length; ++i) {
            amounts[i] = ms[i].amount;
        }
    }

    /// @notice Index of the milestone in play: the first one not yet released. Equals the
    ///         milestone count once the agreement is completed.
    function currentMilestone(uint256 id) external view returns (uint256) {
        return _agreements[id].current;
    }

    /// @notice One milestone's amount, status and submission time (0 if never submitted).
    function getMilestone(uint256 id, uint256 index)
        external
        view
        returns (uint256 amount, MilestoneStatus status, uint64 submittedAt)
    {
        Milestone storage m = _agreements[id].milestones[index];
        return (m.amount, m.status, m.submittedAt);
    }

    /// @notice When a milestone was disputed (0 if never) and the arbiter's deadline to rule.
    function getDispute(uint256 id, uint256 index)
        external
        view
        returns (uint64 disputedAt, uint256 ruleBy)
    {
        disputedAt = _agreements[id].milestones[index].disputedAt;
        ruleBy = disputedAt == 0 ? 0 : uint256(disputedAt) + RULING_WINDOW;
    }

    /// @notice Money of this agreement still held in escrow (deposited, not yet released or
    ///         refunded).
    function heldAmount(uint256 id) external view returns (uint256 held) {
        Agreement storage a = _agreements[id];
        if (a.status != Status.Funded) return 0;
        for (uint256 i = a.current; i < a.milestones.length; ++i) {
            held += a.milestones[i].amount;
        }
    }

    // ---------------------------------------------------------------- internal

    function _currentMilestone(Agreement storage a) private view returns (Milestone storage) {
        if (a.status != Status.Funded) revert WrongStatus(a.status);
        return a.milestones[a.current];
    }

    /// @dev Credits the consultant (pull payment) and moves on. Moves no tokens.
    function _release(uint256 id, Agreement storage a, Milestone storage m, ReleaseReason reason)
        private
    {
        m.status = MilestoneStatus.Released;
        withdrawable[a.token][a.consultant] += m.amount;
        emit MilestoneReleased(id, a.current, m.amount, reason);
        _advance(id, a);
    }

    /// @dev Credits the client (pull payment) and moves on. Moves no tokens.
    function _refund(uint256 id, Agreement storage a, Milestone storage m) private {
        m.status = MilestoneStatus.Refunded;
        withdrawable[a.token][a.client] += m.amount;
        emit MilestoneRefunded(id, a.current, m.amount);
        _advance(id, a);
    }

    /// @dev Moves to the next milestone; after the last one, the agreement is completed.
    function _advance(uint256 id, Agreement storage a) private {
        a.current += 1;
        if (a.current == a.milestones.length) {
            a.status = Status.Completed;
            emit AgreementCompleted(id);
        }
    }
}
