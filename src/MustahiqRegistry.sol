// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {AccessControlDefaultAdminRules} from
    "@openzeppelin/contracts/access/extensions/AccessControlDefaultAdminRules.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IMustahiqRegistry} from "./interfaces/IMustahiqRegistry.sol";
import {ZakatRoles} from "./base/ZakatRoles.sol";

/// @notice Daftar mustahik (hanya hash) sekaligus sumber peran seluruh sistem.
/// @dev Satu alamat hanya boleh memegang satu peran.
contract MustahiqRegistry is IMustahiqRegistry, AccessControlDefaultAdminRules, Pausable, ReentrancyGuard {
    mapping(bytes32 => Mustahiq) private _mustahiqs;

    error ZeroHash();
    error AlreadyRegistered(bytes32 beneficiaryIdHash);
    error NotRegistered(bytes32 beneficiaryIdHash);
    error InvalidValidity(uint64 validUntil);
    error RoleConflict(address account);
    error MustahiqInactive(bytes32 beneficiaryIdHash);
    error MustahiqStillActive(bytes32 beneficiaryIdHash);
    error SurveyNotVerified();

    event MustahiqRegistered(bytes32 indexed beneficiaryIdHash, Asnaf category, bytes32 verificationHash, uint64 validUntil);
    event MustahiqUpdated(bytes32 indexed beneficiaryIdHash, Asnaf category, bytes32 verificationHash, uint64 validUntil);
    event MustahiqReinstated(bytes32 indexed beneficiaryIdHash, Asnaf category, bytes32 verificationHash, uint64 validUntil);
    event MustahiqRevoked(bytes32 indexed beneficiaryIdHash, address indexed verifier);

    constructor(
        uint48 adminDelay,
        address admin,
        address verifier,
        address bridgeRecorder,
        address distributor,
        address auditor
    ) AccessControlDefaultAdminRules(adminDelay, admin) {
        _grantRole(ZakatRoles.VERIFIER_ROLE, verifier);
        // address(0) = peran bridge dibuka belakangan oleh admin, setelah verifikasi deploy.
        if (bridgeRecorder != address(0)) _grantRole(ZakatRoles.BRIDGE_RECORDER_ROLE, bridgeRecorder);
        _grantRole(ZakatRoles.DISTRIBUTOR_ROLE, distributor);
        _grantRole(ZakatRoles.AUDITOR_ROLE, auditor);
    }

    /// @notice Boleh menyimpan draf dengan surveyVerified == false.
    /// @dev PENTING: isEligible SELALU false selama surveyVerified == false.
    function registerMustahiq(
        bytes32 beneficiaryIdHash,
        Asnaf category,
        bytes32 verificationHash,
        uint64 validUntil,
        bool surveyVerified
    ) external onlyRole(ZakatRoles.VERIFIER_ROLE) whenNotPaused nonReentrant {
        if (_mustahiqs[beneficiaryIdHash].beneficiaryIdHash != bytes32(0)) {
            revert AlreadyRegistered(beneficiaryIdHash);
        }
        _write(beneficiaryIdHash, category, verificationHash, validUntil, surveyVerified);
        emit MustahiqRegistered(beneficiaryIdHash, category, verificationHash, validUntil);
    }

    /// @notice Verifikasi ulang mustahik yang masih aktif (boleh sudah kedaluwarsa).
    /// Boleh menyimpan draf dengan surveyVerified == false.
    /// @dev PENTING: isEligible SELALU false selama surveyVerified == false.
    function updateMustahiq(
        bytes32 beneficiaryIdHash,
        Asnaf category,
        bytes32 verificationHash,
        uint64 validUntil,
        bool surveyVerified
    ) external onlyRole(ZakatRoles.VERIFIER_ROLE) whenNotPaused nonReentrant {
        if (_mustahiqs[beneficiaryIdHash].beneficiaryIdHash == bytes32(0)) {
            revert NotRegistered(beneficiaryIdHash);
        }
        if (!_mustahiqs[beneficiaryIdHash].active) revert MustahiqInactive(beneficiaryIdHash);
        _write(beneficiaryIdHash, category, verificationHash, validUntil, surveyVerified);
        emit MustahiqUpdated(beneficiaryIdHash, category, verificationHash, validUntil);
    }

    /// @notice Mengaktifkan kembali mustahik yang dicabut. Survei ulang wajib sudah lolos.
    function reinstateMustahiq(
        bytes32 beneficiaryIdHash,
        Asnaf category,
        bytes32 verificationHash,
        uint64 validUntil,
        bool surveyVerified
    ) external onlyRole(ZakatRoles.VERIFIER_ROLE) whenNotPaused nonReentrant {
        if (_mustahiqs[beneficiaryIdHash].beneficiaryIdHash == bytes32(0)) {
            revert NotRegistered(beneficiaryIdHash);
        }
        if (_mustahiqs[beneficiaryIdHash].active) revert MustahiqStillActive(beneficiaryIdHash);
        if (!surveyVerified) revert SurveyNotVerified();
        _write(beneficiaryIdHash, category, verificationHash, validUntil, surveyVerified);
        emit MustahiqReinstated(beneficiaryIdHash, category, verificationHash, validUntil);
    }

    /// @dev Sengaja tetap bisa dipanggil saat pause (tindakan pengamanan).
    function revokeMustahiq(bytes32 beneficiaryIdHash) external onlyRole(ZakatRoles.VERIFIER_ROLE) nonReentrant {
        if (_mustahiqs[beneficiaryIdHash].beneficiaryIdHash == bytes32(0)) {
            revert NotRegistered(beneficiaryIdHash);
        }
        _mustahiqs[beneficiaryIdHash].active = false;
        emit MustahiqRevoked(beneficiaryIdHash, msg.sender);
    }

    function isEligible(bytes32 beneficiaryIdHash) external view returns (bool, Asnaf) {
        Mustahiq storage m = _mustahiqs[beneficiaryIdHash];
        bool ok = m.active && m.surveyVerified && m.validUntil >= block.timestamp;
        return (ok, m.category);
    }

    function getMustahiq(bytes32 beneficiaryIdHash) external view returns (Mustahiq memory) {
        return _mustahiqs[beneficiaryIdHash];
    }

    function pause() external onlyRole(ZakatRoles.DEFAULT_ADMIN_ROLE) {
        _pause();
    }

    function unpause() external onlyRole(ZakatRoles.DEFAULT_ADMIN_ROLE) {
        _unpause();
    }

    function _write(
        bytes32 id,
        Asnaf category,
        bytes32 verificationHash,
        uint64 validUntil,
        bool surveyVerified
    ) private {
        if (id == bytes32(0) || verificationHash == bytes32(0)) revert ZeroHash();
        if (validUntil <= block.timestamp) revert InvalidValidity(validUntil);
        _mustahiqs[id] = Mustahiq(true, category, id, verificationHash, validUntil, surveyVerified);
    }

    function _grantRole(bytes32 role, address account) internal override returns (bool) {
        if (account == address(0)) revert RoleConflict(account);
        bytes32[5] memory roles = [
            ZakatRoles.DEFAULT_ADMIN_ROLE,
            ZakatRoles.VERIFIER_ROLE,
            ZakatRoles.BRIDGE_RECORDER_ROLE,
            ZakatRoles.DISTRIBUTOR_ROLE,
            ZakatRoles.AUDITOR_ROLE
        ];
        for (uint256 i; i < roles.length; ++i) {
            if (roles[i] != role && hasRole(roles[i], account)) revert RoleConflict(account);
        }
        return super._grantRole(role, account);
    }
}
