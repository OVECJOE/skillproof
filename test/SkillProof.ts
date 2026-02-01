import { HardhatEthers } from "@nomicfoundation/hardhat-ethers/types";
import { expect } from "chai";
import hre from "hardhat";

describe("SkillProof", function () {
    let ethers: HardhatEthers;
    let loadFixture: <T>(fn: () => Promise<T>) => Promise<T>;

    before(async function () {
        const { ethers: e, networkHelpers } = await hre.network.connect();
        ethers = e;
        loadFixture = networkHelpers.loadFixture;
    })

    async function deploySkillProofFixture() {
        // Get test accounts
        const [owner, alice, bob, charlie] = await ethers.getSigners();

        // Deploy contract
        const SkillProof = await ethers.getContractFactory("SkillProof");
        const skillProof = await SkillProof.deploy();

        return { skillProof, owner, alice, bob, charlie };
    }

    describe("Deployment", function () {
        it("Should deploy successfully", async function () {
            const { skillProof } = await loadFixture(deploySkillProofFixture);
            expect(await skillProof.getAddress()).to.be.properAddress;
        });

        it("Should set the right owner", async function () {
            const { skillProof, owner } = await loadFixture(deploySkillProofFixture);
            expect(await skillProof.owner()).to.equal(owner.address);
        })
    });

    describe("Attestations", function () {
        describe("Issuing Attestations", function () {
            it("Should allow alice to attest bob's skill", async function () {
                const { skillProof, alice, bob } = await loadFixture(deploySkillProofFixture);

                const skill = "solidity";
                const competency = "gas-optimization";
                const confidenceLevel = 5;
                const projectContext = "ipfs://QmX...";

                await skillProof.connect(alice).attest(
                    bob.address,
                    skill,
                    competency,
                    confidenceLevel,
                    projectContext
                );

                const attestations = await skillProof.getAttestations(
                    bob.address,
                    skill,
                    competency
                );

                expect(attestations.length).to.equal(1);
                expect(attestations[0].attestor).to.equal(alice.address);
                expect(attestations[0].confidenceLevel).to.equal(5);
                expect(attestations[0].projectContext).to.equal(projectContext);
                expect(attestations[0].revoked).to.equal(false);
            });
        });

        it("Should emit AttestationIssued event", async function () {
            const { skillProof, alice, bob } = await loadFixture(deploySkillProofFixture);

            await expect(
                skillProof.connect(alice).attest(
                    bob.address,
                    "solidity",
                    "security",
                    5,
                    ""
                )
            ).to.emit(skillProof, "AttestationIssued");
        });

        it("Should prevent self-attestation", async function () {
            const { skillProof, alice } = await loadFixture(deploySkillProofFixture);

            await expect(
                skillProof.connect(alice).attest(
                    alice.address,
                    "solidity",
                    "testing",
                    5,
                    ""
                )
            ).to.be.revertedWithCustomError(skillProof, "CannotAttestSelf");
        });

        it("Should reject invalid confidence levels", async function () {
            const { skillProof, alice, bob } = await loadFixture(deploySkillProofFixture);

            // Too low
            await expect(
                skillProof.connect(alice).attest(bob.address, "solidity", "defi", 0, "")
            ).to.be.revertedWithCustomError(skillProof, "InvalidConfidenceLevel");

            // Too high
            await expect(
                skillProof.connect(alice).attest(bob.address, "solidity", "defi", 6, "")
            ).to.be.revertedWithCustomError(skillProof, "InvalidConfidenceLevel");
        });

        it("Should allow multiple attestations for the same skill", async function () {
            const { skillProof, alice, bob, charlie } = await loadFixture(deploySkillProofFixture);

            await skillProof.connect(alice).attest(bob.address, "solidity", "defi", 5, "");
            await skillProof.connect(charlie).attest(bob.address, "solidity", "defi", 4, "");

            const attestations = await skillProof.getAttestations(bob.address, "solidity", "defi");
            expect(attestations.length).to.equal(2);
        });

        it("Should store different competencies separately", async function () {
            const { skillProof, alice, bob } = await loadFixture(deploySkillProofFixture);

            await skillProof.connect(alice).attest(bob.address, "solidity", "defi", 5, "");
            await skillProof.connect(alice).attest(bob.address, "solidity", "security", 3, "");

            const defiAttestations = await skillProof.getAttestations(bob.address, "solidity", "defi");
            const securityAttestations = await skillProof.getAttestations(bob.address, "solidity", "security");

            expect(defiAttestations.length).to.equal(1);
            expect(securityAttestations.length).to.equal(1);
        });
    });

    describe("Revoking Attestations", function () {
        it("Should allow attestor to revoke", async function () {
            const { skillProof, alice, bob } = await loadFixture(deploySkillProofFixture);

            await skillProof.connect(alice).attest(bob.address, "solidity", "testing", 5, "");

            await expect(
                skillProof.connect(alice).revoke(bob.address, "solidity", "testing", 0)
            ).to.emit(skillProof, "AttestationRevoked");

            const attestations = await skillProof.getAttestations(bob.address, "solidity", "testing");
            expect(attestations[0].revoked).to.be.true;
        });

        it("Should prevent non-attestor from revoking", async function () {
            const { skillProof, alice, bob, charlie } = await loadFixture(deploySkillProofFixture);

            await skillProof.connect(alice).attest(bob.address, "solidity", "testing", 5, "");

            await expect(
                skillProof.connect(charlie).revoke(bob.address, "solidity", "testing", 0)
            ).to.be.revertedWithCustomError(skillProof, "UnauthorizedRevocation");
        });

        it("Should prevent double revocation", async function () {
            const { skillProof, alice, bob } = await loadFixture(deploySkillProofFixture);

            await skillProof.connect(alice).attest(bob.address, "solidity", "testing", 5, "");
            await skillProof.connect(alice).revoke(bob.address, "solidity", "testing", 0);

            await expect(
                skillProof.connect(alice).revoke(bob.address, "solidity", "testing", 0)
            ).to.be.revertedWithCustomError(skillProof, "AlreadyRevoked");
        });
    });

    describe("Reputation Scoring", function () {
        it("Should calculate average score correctly", async function () {
            const { skillProof, alice, bob, charlie } = await loadFixture(deploySkillProofFixture);

            await skillProof.connect(alice).attest(bob.address, "solidity", "defi", 5, "");
            await skillProof.connect(charlie).attest(bob.address, "solidity", "defi", 3, "");

            const score = await skillProof.getScore(bob.address, "solidity", "defi");

            // (5 + 3) / 2 * 100 = 400 (represents 4.0/5.0)
            expect(score).to.equal(400);
        });

        it("Should exclude revoked attestations from score", async function () {
            const { skillProof, alice, charlie, bob } = await loadFixture(deploySkillProofFixture);

            await skillProof.connect(alice).attest(bob.address, "solidity", "defi", 5, "");
            await skillProof.connect(charlie).attest(bob.address, "solidity", "defi", 1, "");

            // Revoke the low score
            await skillProof.connect(charlie).revoke(bob.address, "solidity", "defi", 1);

            const score = await skillProof.getScore(bob.address, "solidity", "defi");

            // Should only count alice's 5
            expect(score).to.equal(500);
        });

        it("Should return 0 for no attestations", async function () {
            const { skillProof, bob } = await loadFixture(deploySkillProofFixture);
            
            const score = await skillProof.getScore(bob.address, "solidity", "defi");
            expect(score).to.equal(0);
        });
    });

    describe("Anti-Spam", function () {
        it("Should require fee after free quota is used", async function () {
            const { skillProof, alice, bob } = await loadFixture(deploySkillProofFixture);

            // Issue 10 free attestations
            for (let i = 0; i < 10; i++) {
                await skillProof.connect(alice).attest(
                    bob.address,
                    `skill${i}`,
                    `comp${i}`,
                    5,
                    ""
                );
            }

            // 11th should require fee
            await expect(
                skillProof.connect(alice).attest(bob.address, "skill11", "comp11", 5, "")
            ).to.be.revertedWithCustomError(skillProof, "InsufficientFee");

            // With fee should work
            const fee = await skillProof.attestationFee();
            await skillProof.connect(alice).attest(
                bob.address,
                "skill11",
                "comp11",
                5,
                "",
                { value: fee }
            );
        });
    });
});
