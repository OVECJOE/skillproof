// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import "forge-std/Test.sol";
import "./TrustBounty.sol";
import "./SkillProof.sol";

contract TrustBountyTest is Test {
    TrustBounty public trustBounty;
    SkillProof public skillProof;

    address public owner;
    address public alice; // Client
    address public bob; // Worker
    address public charlie; // Another user

    // Events to test
    event BountyCreated(uint256 bountyId, address indexed client, uint256 reward);
    event ApplicationSubmitted(uint256 indexed bountyId, address indexed worker);
    event ApplicationAccepted(uint256 indexed bountyId, address indexed worker);
    event WorkSubmitted(uint256 indexed bountyId, string submissionHash);
    event WorkApproved(uint256 indexed bountyId, address indexed worker, uint256 payment);
    event DisputeRaised(uint256 indexed bountyId, address indexed initiator);
    
    function setUp() public {
        // Set up accounts
        owner = address(this);
        alice = makeAddr("alice");
        bob = makeAddr("bob");
        charlie = makeAddr("charlie");

        // Fund accounts
        vm.deal(alice, 100 ether);
        vm.deal(bob, 10 ether);
        vm.deal(charlie, 10 ether);

        // Deploy contracts
        skillProof = new SkillProof();
        trustBounty = new TrustBounty(address(skillProof));

        // Set up Bob's reputation
        // Alice attests Bob's Solidity security skills
        vm.prank(alice);
        skillProof.attest(bob, "solidity", "security", 5, "github.com/bob/audit1");

        vm.prank(charlie);
        skillProof.attest(bob, "solidity", "security", 5, "github.com/bob/audit2");

        // Verify Bob's reputation score
        uint256 bobScore = skillProof.getScore(bob, "solidity", "security");
        assertEq(bobScore, 500, "Bob should have 5.0 score");
    }

    // ============ BOUNTY CREATION TESTS ============

    function testCreateBounty() public {
        vm.startPrank(alice);

        uint256 bountyId = trustBounty.createBounty{value: 1 ether}(
            "Audit my DeFi contract",
            "Need security audit for my lending protocol",
            "solidity",
            "security",
            400, // Minimum reputation score of 4.0
            2, // 2 minimum attestations
            7 days // Deadline
        );

        vm.stopPrank();

        // Verify bounty was created
        TrustBounty.Bounty memory bounty = trustBounty.getBounty(bountyId);
        assertEq(bounty.client, alice);
        assertEq(bounty.reward, 1 ether);
        assertEq(bounty.title, "Audit my DeFi contract");
        assertEq(bounty.status, TrustBounty.BountyStatus.Open);
    }

    function testCannotCreateBountyWithWithZeroReward() public {
        vm.startPrank(alice);

        vm.expectRevert(TrustBounty.InvalidReward.selector);
        trustBounty.createBounty{value: 0}(
            "Test",
            "Test description",
            "solidity",
            "security",
            400,
            2,
            7 days
        );

        vm.stopPrank();
    }

    function testCannotCreateBountyWithInsufficientValue() public {
        vm.startPrank(alice);

        vm.expectRevert(TrustBounty.InvalidReward.selector);
        trustBounty.createBounty{value: 0.5 ether}(
            "Test",
            "Test description",
            "solidity",
            "security",
            400,
            2,
            7 days
        );

        vm.stopPrank();
    }

    // ============ APPLICATION TESTS ============

    function testApplyToBounty() public {
        // Alice creates bounty
        vm.prank(alice);
        uint256 bountyId = trustBounty.createBounty{value: 1 ether}(
            "Audit my DeFi contract",
            "Need security audit for my lending protocol",
            "solidity",
            "security",
            400,
            2,
            7 days
        );

        // Bob applies to bounty
        vm.prank(bob);
        vm.expectEmit(true, true, false, false);
        emit ApplicationSubmitted(bountyId, bob);

        trustBounty.applyToBounty(bountyId, "I have 5 years of audit experience");

        // Verify application
        TrustBounty.Application[] memory applications = trustBounty.getApplications(bountyId);
        assertEq(applications.length, 1);
        assertEq(applications[0].worker, bob);
        assertTrue(applications[0].status == TrustBounty.ApplicationStatus.Pending);
    }

    function testCannotApplyWithoutRequiredSkills() public {
        // Alice creates bounty requiring high score
        vm.prank(alice);
        uint256 bountyId = trustBounty.createBounty{value: 1 ether}(
            "Audit my DeFi contract",
            "Need security audit for my lending protocol",
            "solidity",
            "security",
            450,
            5, // 5 min attestations (Bob only has 2)
            7 days
        );

        // Bob tries to verify but doesn't meet requirements
        vm.prank(bob);
        vm.expectRevert(TrustBounty.InsufficientSkills.selector);
        trustBounty.applyToBounty(bountyId, "I'm still learning");
    }

    function testCannotApplyTwice() public {
        vm.prank(alice);
        uint256 bountyId = trustBounty.createBounty{value: 1 ether}(
            "Test",
            "Test description",
            "solidity",
            "security",
            400,
            2,
            7 days
        );

        vm.startPrank(bob);
        trustBounty.applyToBounty(bountyId, "First application");

        vm.expectRevert(TrustBounty.AlreadyApplied.selector);
        trustBounty.applyToBounty(bountyId, "Second application");
        vm.stopPrank();
    }
}
