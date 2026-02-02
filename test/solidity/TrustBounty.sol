// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import "forge-std/Test.sol";
import "../../contracts/TrustBounty.sol";
import "../../contracts/SkillProof.sol";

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
    event DisputeRaised(uint256 indexed bountyId, address indexed initiator, string reason);
    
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
        assertEq(bounty.client, alice, "Client should be Alice");
        assertEq(bounty.reward, 1 ether, "Reward should be 1 ether");
        assertEq(bounty.title, "Audit my DeFi contract", "Title should match");
        assertTrue(bounty.status == TrustBounty.BountyStatus.Open, "Status should be Open");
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
        assertEq(applications.length, 1, "There should be one application");
        assertEq(applications[0].worker, bob, "Worker should be Bob");
        assertTrue(applications[0].status == TrustBounty.ApplicationStatus.Pending, "Application status should be Pending");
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

    // ============ ACCEPTANCE TESTS ============

    function testAcceptApplication() public {
        // Create bounty and apply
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

        vm.prank(bob);
        trustBounty.applyToBounty(bountyId, "I have 5 years of audit experience");

        // Alice accepts Bob's application
        vm.prank(alice);
        vm.expectEmit(true, true, false, false);
        emit ApplicationAccepted(bountyId, bob);

        trustBounty.acceptApplication(bountyId, bob);

        // Verify
        TrustBounty.Bounty memory bounty = trustBounty.getBounty(bountyId);
        assertEq(bounty.worker, bob, "Worker should be Bob");
        assertTrue(bounty.status == TrustBounty.BountyStatus.InProgress, "Status should be InProgress");
    }

    function testOnlyClientCanAcceptApplication() public {
        // Alice creates bounty and Bob applies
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

        vm.prank(bob);
        trustBounty.applyToBounty(bountyId, "Application");

        // Charlie tries to accept
        vm.prank(charlie);
        vm.expectRevert(TrustBounty.Unauthorized.selector);
        trustBounty.acceptApplication(bountyId, bob);
    }

    // ============ SUBMISSION TESTS ============

    function testSubmitWork() public {
        // Create, apply, accept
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

        vm.prank(bob);
        trustBounty.applyToBounty(bountyId, "I have 5 years of audit experience");

        vm.prank(alice);
        trustBounty.acceptApplication(bountyId, bob);

        // Bob submits work
        vm.prank(bob);
        vm.expectEmit(true, false, false, false);
        emit WorkSubmitted(bountyId, "ipfs://QmXXX...");

        trustBounty.submitWork(bountyId, "ipfs://QmXXX...");

        // Verify
        TrustBounty.Bounty memory bounty = trustBounty.getBounty(bountyId);
        assertEq(bounty.submissionHash, "ipfs://QmXXX...", "Submission hash should match");
    }

    function testOnlyAssignedWorkerCanSubmit() public {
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

        vm.prank(bob);
        trustBounty.applyToBounty(bountyId, "Application");

        vm.prank(alice);
        trustBounty.acceptApplication(bountyId, bob);

        // Charlie tries to submit work
        vm.prank(charlie);
        vm.expectRevert(TrustBounty.Unauthorized.selector);
        trustBounty.submitWork(bountyId, "ipfs://fake");
    }

    function testCannotSubmitAfterDeadline() public {
        vm.prank(alice);
        uint256 bountyId = trustBounty.createBounty{value: 1 ether}(
            "Test",
            "Test description",
            "solidity",
            "security",
            400,
            2,
            1 days
        );

        vm.prank(bob);
        trustBounty.applyToBounty(bountyId, "Application");

        vm.prank(alice);
        trustBounty.acceptApplication(bountyId, bob);

        // Fast forward past deadline
        vm.warp(block.timestamp + 8 days);

        // Bob tries to submit work
        vm.prank(bob);
        vm.expectRevert(TrustBounty.DeadlinePassed.selector);
        trustBounty.submitWork(bountyId, "ipfs://lateSubmission");
    }

    // ============ APPROVAL & PAYMENT TESTS ============

    function testApproveWorkAndPay() public {
        // Full workflow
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

        vm.prank(bob);
        trustBounty.applyToBounty(bountyId, "Application");

        vm.prank(alice);
        trustBounty.acceptApplication(bountyId, bob);

        vm.prank(bob);
        trustBounty.submitWork(bountyId, "ipfs://QmXXX...");

        // Record Bob's balance before approval
        uint256 bobBalanceBefore = bob.balance;

        // Alice approves work
        vm.prank(alice);
        vm.expectEmit(true, true, false, false);
        emit WorkApproved(bountyId, bob, 0.98 ether); // 98% after 2% fee

        trustBounty.approveWork(bountyId);

        // Verify Bob received payment
        uint256 bobBalanceAfter = bob.balance;
        assertEq(bobBalanceAfter - bobBalanceBefore, 0.98 ether, "Bob should receive 0.98 ether");

        // Verify bounty status
        TrustBounty.Bounty memory bounty = trustBounty.getBounty(bountyId);
        assertTrue(bounty.status == TrustBounty.BountyStatus.Completed, "Status should be Completed");
    }

    function testProtocolFeesAccumulate() public {
        // Create and complete a bounty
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

        vm.prank(bob);
        trustBounty.applyToBounty(bountyId, "Application");

        vm.prank(alice);
        trustBounty.acceptApplication(bountyId, bob);

        vm.prank(bob);
        trustBounty.submitWork(bountyId, "ipfs://QmXXX...");

        vm.prank(alice);
        trustBounty.approveWork(bountyId);

        // Check protocol fees
        uint256 fees = trustBounty.protocolFees();
        assertEq(fees, 0.02 ether, "Protocol fees should be 0.02 ether");
    }

    // ============ CANCELLATION TESTS ============

    function testClientCanCancelOpenBounty() public {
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

        uint256 aliceBalanceBefore = alice.balance;

        vm.prank(alice);
        trustBounty.cancelBounty(bountyId);

        // Verify refund
        uint256 aliceBalanceAfter = alice.balance;
        assertEq(aliceBalanceAfter - aliceBalanceBefore, 1 ether, "Alice should be refunded 1 ether");

        // Verify status
        TrustBounty.Bounty memory bounty = trustBounty.getBounty(bountyId);
        assertTrue(bounty.status == TrustBounty.BountyStatus.Cancelled);
    }

    function testCannotCancelInProgressBounty() public {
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

        vm.prank(bob);
        trustBounty.applyToBounty(bountyId, "Application");

        vm.prank(alice);
        trustBounty.acceptApplication(bountyId, bob);

        // Try to cancel in progress bounty
        vm.prank(alice);
        vm.expectRevert(TrustBounty.InvalidStatus.selector);
        trustBounty.cancelBounty(bountyId);
    }

    // ============ DISPUTE TESTS ============

    function testRaiseDispute() public {
        // Full workflow to dispute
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

        vm.prank(bob);
        trustBounty.applyToBounty(bountyId, "Application");

        vm.prank(alice);
        trustBounty.acceptApplication(bountyId, bob);

        vm.prank(bob);
        trustBounty.submitWork(bountyId, "ipfs://deliverable");

        // Alice disputes the work
        vm.prank(alice);
        vm.expectEmit(true, true, false, false);
        emit DisputeRaised(bountyId, alice, "Work is incomplete");

        trustBounty.raiseDispute(bountyId, "Work is incomplete");

        // Verify bounty status
        TrustBounty.Bounty memory bounty = trustBounty.getBounty(bountyId);
        assertTrue(bounty.status == TrustBounty.BountyStatus.Disputed);
    }

    function testCannotDisputeBeforeSubmission() public {
        vm.prank(alice);
        uint256 bountyId = trustBounty.createBounty{value: 1 ether}(
            "Test",
            "Test",
            "solidity",
            "security",
            400,
            2,
            7 days
        );
        
        vm.prank(bob);
        trustBounty.applyToBounty(bountyId, "Application");
        
        vm.prank(alice);
        trustBounty.acceptApplication(bountyId, bob);
        
        // Try to dispute before submission
        vm.prank(alice);
        vm.expectRevert(TrustBounty.NoSubmission.selector);
        trustBounty.raiseDispute(bountyId, "Too early");
    }

    // ============ EDGE CASE TESTS ============

    function testMultipleApplicationsToSameBounty() public {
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

        // Set up Charlie's skills
        vm.prank(alice);
        skillProof.attest(charlie, "solidity", "security", 4, "");

        vm.prank(bob);
        skillProof.attest(charlie, "solidity", "security", 5, "");

        // Both Bob and Charlie apply
        vm.prank(bob);
        trustBounty.applyToBounty(bountyId, "Bob's application");
        
        vm.prank(charlie);
        trustBounty.applyToBounty(bountyId, "Charlie's application");

        // Verify both applications exist
        TrustBounty.Application[] memory applications = trustBounty.getApplications(bountyId);
        assertEq(applications.length, 2, "Should have two applications");
    }

    function testFuzzCreateBountyWithVariousRewards(uint256 reward) public {
        vm.assume(reward > 0.001 ether && reward < 100 ether);

        vm.deal(alice, reward + 1 ether);

        vm.prank(alice);
        uint256 bountyId = trustBounty.createBounty{value: reward}(
            "Fuzz Test Bounty",
            "Testing various reward amounts",
            "solidity",
            "security",
            300,
            1,
            7 days
        );

        TrustBounty.Bounty memory bounty = trustBounty.getBounty(bountyId);
        assertEq(bounty.reward, reward, "Reward should match the fuzzed value");
    }
}
