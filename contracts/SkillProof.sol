// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/**
 * @title SkillProof
 * @notice Decentralized skill verification through peer attestations.
 * @dev Production-grade implementation with gas optimization.
 * @author OVECJOE
 */

contract SkillProof {
    // ============ TYPE DECLARATIONS ============

    /**
     * @dev Attestation structure
     * @param attestor Address of the person who vouched
     * @param confidenceLevel Level of confidence in the skill (1-5)
     * @param timestamp When the attestation was created
     * @param revoked Whether the attestation has been revoked
     * @param projectContext IPFS hash or GitHub link for context
     */
    struct Attestation {
        address attestor;
        uint8 confidenceLevel;
        uint40 timestamp;
        bool revoked;
        string projectContext;
    }

    // ============ STATE VARIABLES ============

    address public owner;

    // user -> skillId -> competencyId -> attestations
    mapping(address => mapping(bytes32 => mapping(bytes32 => Attestation[]))) private attestations;

    // Track attestation counts per user (for anti-spam)
    mapping(address => uint256) public attestationCount;

    // Configuration
    uint256 public constant MAX_FREE_ATTESTATIONS = 10;
    uint256 public attestationFee = 0.001 ether;

    // ============ EVENTS ============


    /**
     * @dev Emitted when an attestation is issued
     */
    event AttestationIssued(
        address indexed recipient,
        bytes32 indexed skillId,
        bytes32 indexed competencyId,
        address attestor,
        uint8 confidenceLevel,
        uint256 attestationIndex
    );

    /**
     * @dev Emitted when an attestation is revoked
     */
    event AttestationRevoked(
        address indexed recipient,
        bytes32 indexed skillId,
        bytes32 indexed competencyId,
        address attestor,
        uint256 attestationIndex
    );

    event FeeUpdated(uint256 newFee);

    // ============ ERRORS ============

    error InvalidConfidenceLevel();
    error CannotAttestSelf();
    error InsufficientFee();
    error AttestationNotFound();
    error UnauthorizedRevocation();
    error AlreadyRevoked();
    error NotOwner();

    // ============ MODIFIERS ============

    modifier onlyOwner() {
        if (msg.sender != owner) {
            revert NotOwner();
        }
        _;
    }

    modifier validConfidence(uint8 level) {
        if (level < 1 || level > 5) {
            revert InvalidConfidenceLevel();
        }
        _;
    }

    constructor() {
        owner = msg.sender;
    }

    // ============ EXTERNAL FUNCTIONS ============

    /**
     * @notice Issue a skill attestation for another user
     * @param _recipient Address receiving attestation
     * @param _skill Skill name (e.g., "solidity")
     * @param _competency Specific competency (e.g., "gas-optimization")
     * @param _confidenceLevel Confidence level (1-5)
     * @param _projectContext IPFS hash or GitHub URL
     */
    function attest(
        address _recipient,
        string calldata _skill,
        string calldata _competency,
        uint8 _confidenceLevel,
        string calldata _projectContext
    ) external payable validConfidence(_confidenceLevel) {
        // Validation: cannot attest yourself
        if (_recipient == msg.sender) {
            revert CannotAttestSelf();
        }

        // Anti-spam: check if fee required
        if (attestationCount[msg.sender] >= MAX_FREE_ATTESTATIONS) {
            if (msg.value < attestationFee) {
                revert InsufficientFee();
            }
        }

        // Create identifiers (gas-efficient)
        bytes32 skillId = keccak256(bytes(_skill));
        bytes32 competencyId = keccak256(bytes(_competency));

        // Create attestation
        Attestation memory newAttestation = Attestation({
            attestor: msg.sender,
            confidenceLevel: _confidenceLevel,
            timestamp: uint40(block.timestamp),
            revoked: false,
            projectContext: _projectContext
        });

        // Store attestation
        attestations[_recipient][skillId][competencyId].push(newAttestation);
        
        // Get index and update counter
        uint256 attestationIndex = attestations[_recipient][skillId][competencyId].length - 1;
        unchecked {
            attestationCount[msg.sender]++;
        }

        // Emit event
        emit AttestationIssued(
            _recipient,
            skillId,
            competencyId,
            msg.sender,
            _confidenceLevel,
            attestationIndex
        );
    }

    /**
     * @notice Revoke a previously issued attestation
     * @param _recipient Original recipient
     * @param _skill Skill name
     * @param _competency Competency name
     * @param _attestationIndex Index in the attestations array
     */
    function revoke(
        address _recipient,
        string calldata _skill,
        string calldata _competency,
        uint256 _attestationIndex
    ) external {
        bytes32 skillId = keccak256(bytes(_skill));
        bytes32 competencyId = keccak256(bytes(_competency));

        Attestation[] storage userAttestations = attestations[_recipient][skillId][competencyId];

        // Validation
        if (_attestationIndex >= userAttestations.length) {
            revert AttestationNotFound();
        }

        Attestation storage attestation = userAttestations[_attestationIndex];
        if (attestation.attestor != msg.sender) {
            revert UnauthorizedRevocation();
        }

        if (attestation.revoked) {
            revert AlreadyRevoked();
        }

        // Mark as revoked
        attestation.revoked = true;

        // Emit event
        emit AttestationRevoked(
            _recipient,
            skillId,
            competencyId,
            msg.sender,
            _attestationIndex
        );
    }

    // ============ VIEW/PURE FUNCTIONS ============

    /**
     * @notice Get all attestations for a user's skill and competency
     * @param _user Address to query
     * @param _skill Skill name
     * @param _competency Competency name
     * @return Array of attestations
     */
    function getAttestations(
        address _user,
        string calldata _skill,
        string calldata _competency
    ) external view returns (Attestation[] memory) {
        bytes32 skillId = keccak256(bytes(_skill));
        bytes32 competencyId = keccak256(bytes(_competency));
        return attestations[_user][skillId][competencyId];
    }

    /**
     * @notice Get active (non-revoked) attestation count
     * @param _user Address to query
     * @param _skill Skill name
     * @param _competency Competency name
     * @return count Number of active attestations
     */
    function getActiveCount(
        address _user,
        string calldata _skill,
        string calldata _competency
    ) external view returns (uint256 count) {
        bytes32 skillId = keccak256(bytes(_skill));
        bytes32 competencyId = keccak256(bytes(_competency));
        Attestation[] memory userAttestations = attestations[_user][skillId][competencyId];

        for (uint256 i = 0; i < userAttestations.length; i++) {
            if (!userAttestations[i].revoked) {
                count++;
            }
        }
    }

    /**
     * @notice Calculate reputation score (average confidence level)
     * @param _user Address to query
     * @param _skill Skill name
     * @param _competency Competency name
     * @return score Average confidence level scaled by 100 (e.g., 450 = 4.5/5)
     */
    function getScore(
        address _user,
        string calldata _skill,
        string calldata _competency
    ) external view returns (uint256) {
        bytes32 skillId = keccak256(bytes(_skill));
        bytes32 competencyId = keccak256(bytes(_competency));
        Attestation[] memory userAttestations = attestations[_user][skillId][competencyId];

        if (userAttestations.length == 0) return 0;

        uint256 sum = 0;
        uint256 activeCount = 0;

        for (uint256 i = 0; i < userAttestations.length; i++) {
            if (!userAttestations[i].revoked) {
                sum += userAttestations[i].confidenceLevel;
                activeCount++;
            }
        }
        
        if (activeCount == 0) return 0;
        
        // Return score scaled by 100 (e.g., 450 = 4.5/5)
        return (sum * 100) / activeCount;
    }

    // ============ OWNER FUNCTIONS ============

    /**
     * @notice Update attestation fee (owner only)
     * @param _newFee New fee in wei
     */
    function updateFee(uint256 _newFee) external onlyOwner {
        attestationFee = _newFee;
        emit FeeUpdated(_newFee);
    }

    /**
     * @notice Withdraw collected fees (owner only)
     */
    function withdraw() external onlyOwner {
        (bool success, ) = owner.call{value: address(this).balance}("");
        require(success, "Transfer failed");
    }
}
