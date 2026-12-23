// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

library ZakatRoles {
    bytes32 internal constant DEFAULT_ADMIN_ROLE = 0x00;
    bytes32 internal constant VERIFIER_ROLE = keccak256("VERIFIER_ROLE");
    bytes32 internal constant BRIDGE_RECORDER_ROLE = keccak256("BRIDGE_RECORDER_ROLE");
    bytes32 internal constant DISTRIBUTOR_ROLE = keccak256("DISTRIBUTOR_ROLE");
    bytes32 internal constant AUDITOR_ROLE = keccak256("AUDITOR_ROLE");
}
