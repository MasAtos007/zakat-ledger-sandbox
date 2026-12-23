// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IMustahiqRegistry {
    enum Asnaf { Fakir, Miskin, Amil, Mualaf, Riqab, Gharimin, Fisabilillah, IbnuSabil }

    struct Mustahiq {
        bool active;
        Asnaf category;
        bytes32 beneficiaryIdHash;
        bytes32 verificationHash;
        uint64 validUntil;
        bool surveyVerified; // hasil survei lapangan amil, bukan KYC pihak ketiga
    }

    function isEligible(bytes32 beneficiaryIdHash) external view returns (bool, Asnaf);
}
