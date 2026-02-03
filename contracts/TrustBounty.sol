// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "./SkillProof.sol";

/**
 * @title TrustBounty
 * @notice Decentralized skill-verified escrow for freelance work
 * @dev Uses SkillProof for automatic credential verification
 * 
 * Features:
 * - Skill-gated bounties (auto-verify skills via SkillProof)
 * - Trustless escrow (funds held until work is approved)
 * - Dispute resolution
 * - 2% protocol fee
 * - Reputation building
 */
contract TrustBounty is ReentrancyGuard {
    // ============ TYPE DECLARATIONS ============

    enum BountyStatus {
        Open,
        InProgress,
        Completed,
        Cancelled,
        Disputed
    }

    enum ApplicationStatus {
        Pending,
        Accepted,
        Rejected
    }

    enum DisputeStatus {
        Open,
        ResolvedForClient,
        ResolvedForWorker
    }

    struct SkillRequirement {
        string skill;
        string competency;
        uint16 minScore; // 0-500 (represents 0.0-5.0)
        uint8 minAttestations;
    }

    struct Bounty {
        address client;
        uint256 reward;
        string title;
        string description;
        BountyStatus status;
        SkillRequirement skillReq;
        address worker;
        string submissionHash;
        uint40 createdAt;
        uint40 deadline;
    }

    struct Application {
        address worker;
        string coverLetter;
        uint40 appliedAt;
        ApplicationStatus status;
    }

    struct Dispute {
        address initiator;
        string reason;
        DisputeStatus status;
        uint40 createdAt;
    }

    // ============ STATE VARIABLES ============

    SkillProof public immutable skillProof;

    uint256 public nextBountyId;
    mapping(uint256 => Bounty) public bounties;
    mapping(uint256 => Application[]) public applications;
    mapping(uint256 => mapping(address => bool)) public hasApplied;
    mapping(uint256 => Dispute) public disputes;

    uint256 public constant PROTOCOL_FEE_BPS = 200; // 2% = 200 basic points
    uint256 public protocolFees;

    address public owner;
    bool public paused;

    // ============ EVENTS ============

    event BountyCreated(
        uint256 indexed bountyId,
        address indexed client,
        uint256 reward,
        string skill,
        string competency
    );
    
    event ApplicationSubmitted(
        uint256 indexed bountyId,
        address indexed worker
    );
    
    event ApplicationAccepted(
        uint256 indexed bountyId,
        address indexed worker
    );
    
    event WorkSubmitted(
        uint256 indexed bountyId,
        string submissionHash
    );
    
    event WorkApproved(
        uint256 indexed bountyId,
        address indexed worker,
        uint256 payment
    );
    
    event BountyCancelled(
        uint256 indexed bountyId
    );
    
    event DisputeRaised(
        uint256 indexed bountyId,
        address indexed initiator,
        string reason
    );
    
    event DisputeResolved(
        uint256 indexed bountyId,
        DisputeStatus resolution
    );

    // ============ ERRORS ============
    error InvalidReward();
    error InvalidDeadline();
    error BountyNotFound();
    error InvalidStatus();
    error Unauthorized();
    error InsufficientSkills();
    error AlreadyApplied();
    error ApplicationNotFound();
    error DeadlinePassed();
    error NoSubmission();
    error DisputeNotFound();
    error TransferFailed();

    constructor(address _skillProof) {
        skillProof = SkillProof(_skillProof);
        owner = msg.sender;
    }

    // ============ MODIFIERS ============

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    modifier whenNotPaused() {
        if (paused) revert Unauthorized();
        _;
    }

    // ============ EXTERNAL FUNCTIONS ============

    /**
     * @notice Create a new bounty with skill requirements
     * @param _title Title of the bounty
     * @param _description Detailed requirements
     * @param _skill Required skill domain
     * @param _competency Required competency
     * @param _minScore Minimum reputation score (0-500)
     * @param _minAttestations Minimum number of attestations
     * @param _duration Time until deadline (in seconds)
     * @return bountyId The created bounty ID
     */
    function createBounty(
        string calldata _title,
        string calldata _description,
        string calldata _skill,
        string calldata _competency,
        uint16 _minScore,
        uint8 _minAttestations,
        uint256 _duration
    ) external payable whenNotPaused returns (uint256 bountyId) {
        if (msg.value == 0) revert InvalidReward();
        if (_duration == 0) revert InvalidDeadline();

        bountyId = nextBountyId++;

        Bounty storage bounty = bounties[bountyId];
        bounty.client = msg.sender;
        bounty.reward = msg.value;
        bounty.title = _title;
        bounty.description = _description;
        bounty.status = BountyStatus.Open;
        bounty.skillReq = SkillRequirement({
            skill: _skill,
            competency: _competency,
            minScore: _minScore,
            minAttestations: _minAttestations
        });
        bounty.deadline = uint40(block.timestamp + _duration);
        bounty.createdAt = uint40(block.timestamp);

        emit BountyCreated(bountyId, msg.sender, msg.value, _skill, _competency);
    }

    /**
     * @notice Apply to a bounty (auto-checks skills via SkillProof)
     * @param _bountyId ID of the bounty to apply for
     * @param _coverLetter Why you're a good fit
     */
    function applyToBounty(
        uint256 _bountyId,
        string calldata _coverLetter
    ) external whenNotPaused {
        Bounty storage bounty = bounties[_bountyId];

        if (bounty.client == address(0)) revert BountyNotFound();
        if (bounty.status != BountyStatus.Open) revert InvalidStatus();
        if (hasApplied[_bountyId][msg.sender]) revert AlreadyApplied();

        // CHECK SKILLS VIA SkILLPROOF
        _verifySkills(msg.sender, bounty.skillReq);

        // Create application
        Application memory app = Application({
            worker: msg.sender,
            coverLetter: _coverLetter,
            appliedAt: uint40(block.timestamp),
            status: ApplicationStatus.Pending
        });

        applications[_bountyId].push(app);
        hasApplied[_bountyId][msg.sender] = true;

        emit ApplicationSubmitted(_bountyId, msg.sender);
    }

    /**
     * @notice Accept a worker's application
     * @param _bountyId ID of the bounty
     * @param _worker Worker to accept
     */
    function acceptApplication(
        uint256 _bountyId,
        address _worker
    ) external whenNotPaused {
        Bounty storage bounty = bounties[_bountyId];

        if (msg.sender != bounty.client) revert Unauthorized();
        if (bounty.status != BountyStatus.Open) revert InvalidStatus();

        // Find and update application
        Application[] storage apps = applications[_bountyId];
        bool found = false;

        for (uint256 i = 0; i < apps.length; i++) {
            if (apps[i].worker == _worker) {
                apps[i].status = ApplicationStatus.Accepted;
                found = true;
                break;
            }
        }

        if (!found) revert ApplicationNotFound();

        // Update bounty
        bounty.worker = _worker;
        bounty.status = BountyStatus.InProgress;

        emit ApplicationAccepted(_bountyId, _worker);
    }

    /**
     * @notice Submit completed work
     * @param _bountyId Bounty ID
     * @param _submissionHash IPFS hash of deliverable
     */
    function submitWork(
        uint256 _bountyId,
        string calldata _submissionHash
    ) external whenNotPaused {
        Bounty storage bounty = bounties[_bountyId];

        if (msg.sender != bounty.worker) revert Unauthorized();
        if (bounty.status != BountyStatus.InProgress) revert InvalidStatus();
        if (block.timestamp > bounty.deadline) revert DeadlinePassed();

        bounty.submissionHash = _submissionHash;

        emit WorkSubmitted(_bountyId, _submissionHash);
    }

    /**
     * @notice Approve work and release payment
     * @param _bountyId Bounty ID
     */
    function approveWork(uint256 _bountyId) external whenNotPaused nonReentrant() {
        Bounty storage bounty = bounties[_bountyId];

        if (msg.sender != bounty.client) revert Unauthorized();
        if (bounty.status != BountyStatus.InProgress) revert InvalidStatus();
        if (bytes(bounty.submissionHash).length == 0) revert NoSubmission();

        // Calculate payment (98% to worker, 2% protocol fee)
        uint256 fee = (bounty.reward * PROTOCOL_FEE_BPS) / 10000;
        uint256 payment = bounty.reward - fee;

        // Update state
        bounty.status = BountyStatus.Completed;
        protocolFees += fee;

        // Transfer payment
        (bool success, ) = bounty.worker.call{value: payment}("");
        if (!success) revert TransferFailed();

        emit WorkApproved(_bountyId, bounty.worker, payment);
    }

    /**
     * @notice Cancel an open bounty and refund client
     * @param _bountyId Bounty ID
     */
    function cancelBounty(uint256 _bountyId) external whenNotPaused {
        Bounty storage bounty = bounties[_bountyId];

        if (msg.sender != bounty.client) revert Unauthorized();
        if (bounty.status != BountyStatus.Open) revert InvalidStatus();

        bounty.status = BountyStatus.Cancelled;

        // Refund client
        (bool success, ) = bounty.client.call{value: bounty.reward}("");
        if (!success) revert TransferFailed();

        emit BountyCancelled(_bountyId);
    }

    /**
     * @notice Raise a dispute about submitted work
     * @param _bountyId Bounty ID
     * @param _reason Reason for dispute
     */
    function raiseDispute(
        uint256 _bountyId,
        string calldata _reason
    ) external whenNotPaused {
        Bounty storage bounty = bounties[_bountyId];

        // Only client or worker can raise dispute
        if (msg.sender != bounty.client && msg.sender != bounty.worker) {
            revert Unauthorized();
        }

        if (bounty.status != BountyStatus.InProgress) revert InvalidStatus();
        if (bytes(bounty.submissionHash).length == 0) revert NoSubmission();

        bounty.status = BountyStatus.Disputed;

        disputes[_bountyId] = Dispute({
            initiator: msg.sender,
            reason: _reason,
            status: DisputeStatus.Open,
            createdAt: uint40(block.timestamp)
        });

        emit DisputeRaised(_bountyId, msg.sender, _reason);
    }

    /**
     * @notice Resolve dispute (simplified - owner decides)
     * @dev In production, this would use stake-weighted voting
     * @param _bountyId Bounty ID
     * @param _favorClient True to favor client, false for worker
     */
    function resolveDispute(
        uint256 _bountyId,
        bool _favorClient
    ) external {
        if (msg.sender != owner) revert Unauthorized();

        Bounty storage bounty = bounties[_bountyId];
        Dispute storage dispute = disputes[_bountyId];

        if (bounty.status != BountyStatus.Disputed) revert InvalidStatus();
        if (dispute.status != DisputeStatus.Open) revert DisputeNotFound();

        if (_favorClient) {
            dispute.status = DisputeStatus.ResolvedForClient;
            bounty.status = BountyStatus.Cancelled;

            // Refund client (minus small penalty for dispute)
            uint256 refund = (bounty.reward * 98) / 100; // 98% refund
            protocolFees += bounty.reward - refund;

            (bool success, ) = bounty.client.call{value: refund}("");
            if (!success) revert TransferFailed();
        } else {
            dispute.status = DisputeStatus.ResolvedForWorker;
            bounty.status = BountyStatus.Completed;

            // Pay worker (minus small penalty for dispute)
            uint256 payment = (bounty.reward * 98) / 100; // 98% payment
            protocolFees += bounty.reward - payment;

            (bool success, ) = bounty.worker.call{value: payment}("");
            if (!success) revert TransferFailed();
        }

        emit DisputeResolved(_bountyId, dispute.status);
    }

    /**
     * @notice Withdraw protocol fees (owner only)
     */
    function withdrawFees() external onlyOwner whenNotPaused {
        uint256 amount = protocolFees;
        protocolFees = 0;

        (bool success, ) = owner.call{value: amount}("");
        if (!success) revert TransferFailed();
    }

    // ============ VIEW FUNCTIONS ============

    /**
     * @notice Get bounty details
     * @param _bountyId Bounty ID
     * @return Bounty details
     */
    function getBounty(uint256 _bountyId) external view returns (Bounty memory) {
        return bounties[_bountyId];
    }

    /**
     * @notice Get all applications for a bounty
     * @param _bountyId Bounty ID
     * @return Array of applications
     */
    function getApplications(uint256 _bountyId) external view returns (Application[] memory) {
        return applications[_bountyId];
    }

    /**
     * @notice Get dispute details
     * @param _bountyId Bounty ID
     * @return Dispute details
     */
    function getDispute(uint256 _bountyId) external view returns (Dispute memory) {
        return disputes[_bountyId];
    }

    // ============ INTERNAL FUNCTIONS ============

    /**
     * @dev Verify worker meets skill requirements via SkillProof
     */
    function _verifySkills(address _worker, SkillRequirement memory _req) internal view {
        // Count active (non-revoked) attestations
        uint256 attestationCount = skillProof.getActiveCount(
            _worker,
            _req.skill,
            _req.competency
        );

        // Check minimum attestations
        if (attestationCount < _req.minAttestations) {
            revert InsufficientSkills();
        }

        // Check reputation score
        uint256 score = skillProof.getScore(_worker, _req.skill, _req.competency);
        if (score < _req.minScore) {
            revert InsufficientSkills();
        }
    }
}
