// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IAccessControl} from "@openzeppelin/contracts/access/IAccessControl.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {ZakatRoles} from "./ZakatRoles.sol";

/// @dev Modul yang membaca peran dari satu sumber (MustahiqRegistry).
abstract contract ZakatModule is Pausable, ReentrancyGuard {
    IAccessControl public immutable accessRegistry;

    error Unauthorized(address account, bytes32 role);
    error ZeroAddress();
    error ZeroHash();
    error ZeroAmount();
    error InvalidDelay();
    error NoPendingProposal();
    error TimelockNotElapsed(uint64 eta);

    constructor(address registry_) {
        if (registry_ == address(0)) revert ZeroAddress();
        accessRegistry = IAccessControl(registry_);
    }

    modifier onlySystemRole(bytes32 role) {
        if (!accessRegistry.hasRole(role, msg.sender)) revert Unauthorized(msg.sender, role);
        _;
    }

    function pause() external onlySystemRole(ZakatRoles.DEFAULT_ADMIN_ROLE) {
        _pause();
    }

    function unpause() external onlySystemRole(ZakatRoles.DEFAULT_ADMIN_ROLE) {
        _unpause();
    }
}
