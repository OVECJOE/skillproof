import hre from "hardhat";

async function main() {
  const skillProofAddress = "0x5FbDB2315678afecb367f032d93F642f64180aa3"; // From deployment
  const trustBountyAddress = "0xe7f1725E7734CE288F8367e1Bb143E90bb3F0512"; // From deployment

  const { ethers } = await hre.network.connect();
  
  // Run in localhost so you have access to multiple accounts
  const [deployer, alice, bob] = await ethers.getSigners();
  
  const SkillProof = await ethers.getContractAt("SkillProof", skillProofAddress);
  const TrustBounty = await ethers.getContractAt("TrustBounty", trustBountyAddress);
  
  console.log("=== TrustBounty Demo ===\n");
  
  // Step 1: Build Bob's reputation
  console.log("1. Alice attests Bob's Solidity security skills...");
  let tx = await SkillProof.connect(alice).attest(
    bob.address,
    "solidity",
    "security",
    5,
    "github.com/bob/audit1"
  );
  await tx.wait();
  console.log("   ✓ Attestation created\n");
  
  // Step 2: Alice creates bounty
  console.log("2. Alice creates security audit bounty (1 ETH)...");
  tx = await TrustBounty.connect(alice).createBounty(
    "Audit my DeFi lending protocol",
    "Need comprehensive security audit of smart contracts",
    "solidity",
    "security",
    400, // 4.0 minimum score
    1,   // 1 minimum attestation
    7 * 24 * 60 * 60, // 7 days
    { value: ethers.parseEther("1.0") }
  );
  const receipt = await tx.wait();
  const bountyId = 0; // First bounty
  console.log("   ✓ Bounty created with ID:", bountyId, "\n");
  
  // Step 3: Bob applies
  console.log("3. Bob applies to bounty...");
  tx = await TrustBounty.connect(bob).applyToBounty(
    bountyId,
    "I have 5 years of smart contract security auditing experience"
  );
  await tx.wait();
  console.log("   ✓ Application submitted (skills auto-verified)\n");
  
  // Step 4: Alice accepts
  console.log("4. Alice accepts Bob's application...");
  tx = await TrustBounty.connect(alice).acceptApplication(bountyId, bob.address);
  await tx.wait();
  console.log("   ✓ Bob is now assigned to the bounty\n");
  
  // Step 5: Bob submits work
  console.log("5. Bob submits completed audit...");
  tx = await TrustBounty.connect(bob).submitWork(
    bountyId,
    "ipfs://QmXXX..." // IPFS hash of audit report
  );
  await tx.wait();
  console.log("   ✓ Work submitted\n");
  
  // Step 6: Alice approves
  console.log("6. Alice reviews and approves work...");
  const bobBalanceBefore = await ethers.provider.getBalance(bob.address);
  
  tx = await TrustBounty.connect(alice).approveWork(bountyId);
  await tx.wait();
  
  const bobBalanceAfter = await ethers.provider.getBalance(bob.address);
  const payment = bobBalanceAfter - bobBalanceBefore;
  
  console.log("   ✓ Payment released:", ethers.formatEther(payment), "ETH");
  console.log("   ✓ Protocol fee:", ethers.formatEther(ethers.parseEther("0.02")), "ETH\n");
  
  console.log("=== Demo Complete ===");
  console.log("Bob earned", ethers.formatEther(payment), "ETH");
  console.log("Platform took 2% fee (vs 20% on Upwork)");
}

main()
  .then(() => process.exit(0))
  .catch((error) => {
    console.error(error);
    process.exit(1);
  });
