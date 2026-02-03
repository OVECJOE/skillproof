import { buildModule } from "@nomicfoundation/hardhat-ignition/modules";

const TrustBountySystemModule = buildModule("TrustBountySystem", (m) => {
    // Deploy SkillProof first
    const skillProof = m.contract("SkillProof");

    // Deploy TrustBounty with SkillProof address
    const trustBounty = m.contract("TrustBounty", [skillProof]);

    return { skillProof, trustBounty };
});

export default TrustBountySystemModule;
