// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ZakatModule} from "./base/ZakatModule.sol";
import {ZakatRoles} from "./base/ZakatRoles.sol";
import {IMustahiqRegistry} from "./interfaces/IMustahiqRegistry.sol";
import {IZakatLedgerVault} from "./interfaces/IZakatLedgerVault.sol";

/// @notice Catatan penyaluran dan audit. Dana rupiah dipindahkan di bank, bukan di sini.
/// @dev Penyaluran golongan Amil memotong akumulator hak amil; golongan lain memotong saldo program.
contract ZakatDisbursementLog is ZakatModule {
    struct Vendor {
        bool active;
        IMustahiqRegistry.Asnaf category;
    }

    struct PendingVendor {
        IMustahiqRegistry.Asnaf category;
        uint64 eta; // 0 = tidak ada usulan
    }

    IZakatLedgerVault public immutable vault;
    uint256 public immutable TIMELOCK_DELAY;

    uint256 public maxDisbursementIDR; // batas per transaksi
    uint256 public pendingLimitIDR;
    uint64 public pendingLimitEta;

    uint256 public dailyLimitIDR; // total semua program per hari UTC
    uint256 public pendingDailyLimitIDR;
    uint64 public pendingDailyLimitEta;
    mapping(uint64 => uint256) public dailyDisbursedIDR; // hari = timestamp / 1 days

    mapping(bytes32 => mapping(bytes32 => Vendor)) public vendors; // programId => vendorIdHash
    mapping(bytes32 => mapping(bytes32 => PendingVendor)) public pendingVendors;
    mapping(bytes32 => bool) public usedBankRefHash;
    mapping(IMustahiqRegistry.Asnaf => uint256) public disbursedByAsnaf;
    mapping(bytes32 => uint256) public disbursedByProgram;

    error UnknownProgram(bytes32 programId);
    error NotEligible(bytes32 beneficiaryIdHash);
    error VendorNotWhitelisted(bytes32 programId, bytes32 vendorIdHash);
    error DuplicateBankRef(bytes32 bankRefHash);
    error LimitExceeded(uint256 limit, uint256 requested);
    error DailyLimitExceeded(uint256 limit, uint256 used, uint256 requested);
    error DailyLimitBelowTxLimit();
    error InvalidVendorCategory();
    error VendorTimelockRequired();

    event ZakatDisbursed(
        bytes32 indexed programId,
        bytes32 indexed recipientIdHash,
        bytes32 indexed bankRefHash,
        uint256 amountIDR,
        IMustahiqRegistry.Asnaf category,
        bool isVendor
    );
    event VendorUpdated(
        bytes32 indexed programId, bytes32 indexed vendorIdHash, IMustahiqRegistry.Asnaf category, bool active
    );
    event DailyLimitProposed(uint256 newLimitIDR, uint64 eta);
    event DailyLimitProposalCancelled(uint256 limitIDR);
    event DailyLimitUpdated(uint256 oldLimitIDR, uint256 newLimitIDR);
    event VendorProposed(
        bytes32 indexed programId, bytes32 indexed vendorIdHash, IMustahiqRegistry.Asnaf category, uint64 eta
    );
    event VendorProposalCancelled(bytes32 indexed programId, bytes32 indexed vendorIdHash);
    event AuditFlagged(bytes32 indexed refId, bytes32 noteHash, address indexed auditor);
    event BankReconciled(
        bytes32 indexed statementHash,
        uint256 bankBalanceIDR,
        uint256 ledgerBalanceIDR,
        bool matched,
        address indexed auditor
    );
    event LimitProposed(uint256 newLimitIDR, uint64 eta);
    event LimitProposalCancelled(uint256 limitIDR);
    event LimitUpdated(uint256 oldLimitIDR, uint256 newLimitIDR);

    constructor(
        address registry_,
        address vault_,
        uint256 delay_,
        uint256 initialLimitIDR,
        uint256 initialDailyLimitIDR
    ) ZakatModule(registry_) {
        if (vault_ == address(0)) revert ZeroAddress();
        if (delay_ < 2 days || delay_ > 30 days) revert InvalidDelay();
        if (initialLimitIDR == 0) revert ZeroAmount();
        if (initialDailyLimitIDR < initialLimitIDR) revert DailyLimitBelowTxLimit();
        dailyLimitIDR = initialDailyLimitIDR;
        vault = IZakatLedgerVault(vault_);
        TIMELOCK_DELAY = delay_;
        maxDisbursementIDR = initialLimitIDR;
    }

    /// @notice Hanya bisa menonaktifkan. Aktivasi wajib lewat proposeVendor -> executeVendor.
    function setVendor(bytes32 programId, bytes32 vendorIdHash, IMustahiqRegistry.Asnaf category, bool active)
        external
        onlySystemRole(ZakatRoles.DEFAULT_ADMIN_ROLE)
        whenNotPaused
    {
        if (active && category == IMustahiqRegistry.Asnaf.Amil) revert InvalidVendorCategory();
        if (active) revert VendorTimelockRequired();
        _revokeVendor(programId, vendorIdHash);
    }

    /// @notice Untuk vendor baru, aktivasi ulang, atau ganti golongan.
    function proposeVendor(bytes32 programId, bytes32 vendorIdHash, IMustahiqRegistry.Asnaf category)
        external
        onlySystemRole(ZakatRoles.DEFAULT_ADMIN_ROLE)
        whenNotPaused
    {
        if (vendorIdHash == bytes32(0)) revert ZeroHash();
        if (!vault.programExists(programId)) revert UnknownProgram(programId);
        if (category == IMustahiqRegistry.Asnaf.Amil) revert InvalidVendorCategory();
        uint64 eta = uint64(block.timestamp + TIMELOCK_DELAY);
        pendingVendors[programId][vendorIdHash] = PendingVendor(category, eta);
        emit VendorProposed(programId, vendorIdHash, category, eta);
    }

    function cancelVendor(bytes32 programId, bytes32 vendorIdHash)
        external
        onlySystemRole(ZakatRoles.DEFAULT_ADMIN_ROLE)
    {
        if (pendingVendors[programId][vendorIdHash].eta == 0) revert NoPendingProposal();
        delete pendingVendors[programId][vendorIdHash];
        emit VendorProposalCancelled(programId, vendorIdHash);
    }

    function executeVendor(bytes32 programId, bytes32 vendorIdHash)
        external
        onlySystemRole(ZakatRoles.DEFAULT_ADMIN_ROLE)
        whenNotPaused
    {
        PendingVendor memory p = pendingVendors[programId][vendorIdHash];
        if (p.eta == 0) revert NoPendingProposal();
        if (block.timestamp < p.eta) revert TimelockNotElapsed(p.eta);
        delete pendingVendors[programId][vendorIdHash];
        vendors[programId][vendorIdHash] = Vendor(true, p.category);
        emit VendorUpdated(programId, vendorIdHash, p.category, true);
    }

    /// @notice Instan dan tetap bisa saat pause. Juga membatalkan usulan yang tertunda.
    function revokeVendor(bytes32 programId, bytes32 vendorIdHash)
        external
        onlySystemRole(ZakatRoles.DEFAULT_ADMIN_ROLE)
    {
        _revokeVendor(programId, vendorIdHash);
    }

    function _revokeVendor(bytes32 programId, bytes32 vendorIdHash) private {
        bool pending = pendingVendors[programId][vendorIdHash].eta != 0;
        if (!vendors[programId][vendorIdHash].active && !pending) {
            revert VendorNotWhitelisted(programId, vendorIdHash);
        }
        if (pending) {
            delete pendingVendors[programId][vendorIdHash];
            emit VendorProposalCancelled(programId, vendorIdHash);
        }
        vendors[programId][vendorIdHash].active = false;
        emit VendorUpdated(programId, vendorIdHash, vendors[programId][vendorIdHash].category, false);
    }

    function disburseToMustahiq(bytes32 programId, bytes32 beneficiaryIdHash, uint256 amountIDR, bytes32 bankRefHash)
        external
        onlySystemRole(ZakatRoles.DISTRIBUTOR_ROLE)
        whenNotPaused
        nonReentrant
    {
        if (beneficiaryIdHash == bytes32(0)) revert ZeroHash();
        (bool ok, IMustahiqRegistry.Asnaf category) =
            IMustahiqRegistry(address(accessRegistry)).isEligible(beneficiaryIdHash);
        if (!ok) revert NotEligible(beneficiaryIdHash);
        _disburse(programId, beneficiaryIdHash, amountIDR, bankRefHash, category, false);
    }

    function disburseToVendor(bytes32 programId, bytes32 vendorIdHash, uint256 amountIDR, bytes32 bankRefHash)
        external
        onlySystemRole(ZakatRoles.DISTRIBUTOR_ROLE)
        whenNotPaused
        nonReentrant
    {
        Vendor memory v = vendors[programId][vendorIdHash];
        if (!v.active) revert VendorNotWhitelisted(programId, vendorIdHash);
        _disburse(programId, vendorIdHash, amountIDR, bankRefHash, v.category, true);
    }

    function _disburse(
        bytes32 programId,
        bytes32 recipient,
        uint256 amountIDR,
        bytes32 bankRefHash,
        IMustahiqRegistry.Asnaf category,
        bool isVendor
    ) private {
        if (bankRefHash == bytes32(0)) revert ZeroHash();
        if (amountIDR == 0) revert ZeroAmount();
        if (!vault.programExists(programId)) revert UnknownProgram(programId);
        if (usedBankRefHash[bankRefHash]) revert DuplicateBankRef(bankRefHash);
        if (amountIDR > maxDisbursementIDR) revert LimitExceeded(maxDisbursementIDR, amountIDR);

        _consumeDailyLimit(amountIDR);
        usedBankRefHash[bankRefHash] = true;
        disbursedByAsnaf[category] += amountIDR;
        disbursedByProgram[programId] += amountIDR;
        emit ZakatDisbursed(programId, recipient, bankRefHash, amountIDR, category, isVendor);

        vault.debit(programId, amountIDR, category == IMustahiqRegistry.Asnaf.Amil);
    }

    /// @dev Fungsi terpisah agar _disburse tidak "stack too deep".
    function _consumeDailyLimit(uint256 amountIDR) private {
        uint64 day = uint64(block.timestamp / 1 days);
        uint256 used = dailyDisbursedIDR[day];
        if (used + amountIDR > dailyLimitIDR) revert DailyLimitExceeded(dailyLimitIDR, used, amountIDR);
        dailyDisbursedIDR[day] = used + amountIDR;
    }

    function proposeDailyLimit(uint256 newLimitIDR)
        external
        onlySystemRole(ZakatRoles.DEFAULT_ADMIN_ROLE)
        whenNotPaused
    {
        if (newLimitIDR == 0) revert ZeroAmount();
        pendingDailyLimitIDR = newLimitIDR;
        pendingDailyLimitEta = uint64(block.timestamp + TIMELOCK_DELAY);
        emit DailyLimitProposed(newLimitIDR, pendingDailyLimitEta);
    }

    function cancelDailyLimit() external onlySystemRole(ZakatRoles.DEFAULT_ADMIN_ROLE) {
        if (pendingDailyLimitEta == 0) revert NoPendingProposal();
        emit DailyLimitProposalCancelled(pendingDailyLimitIDR);
        delete pendingDailyLimitEta;
        delete pendingDailyLimitIDR;
    }

    function executeDailyLimit() external onlySystemRole(ZakatRoles.DEFAULT_ADMIN_ROLE) whenNotPaused {
        uint64 eta = pendingDailyLimitEta;
        if (eta == 0) revert NoPendingProposal();
        if (block.timestamp < eta) revert TimelockNotElapsed(eta);
        uint256 oldLimit = dailyLimitIDR;
        dailyLimitIDR = pendingDailyLimitIDR;
        delete pendingDailyLimitEta;
        delete pendingDailyLimitIDR;
        emit DailyLimitUpdated(oldLimit, dailyLimitIDR);
    }

    /// @dev Auditor tetap bisa mencatat saat sistem di-pause.
    function logAuditNote(bytes32 refId, bytes32 noteHash) external onlySystemRole(ZakatRoles.AUDITOR_ROLE) {
        if (refId == bytes32(0) || noteHash == bytes32(0)) revert ZeroHash();
        emit AuditFlagged(refId, noteHash, msg.sender);
    }

    /// @notice Saldo bank boleh 0. Tidak mengubah saldo program.
    function logBankReconciliation(uint256 bankBalanceIDR, bytes32 statementHash)
        external
        onlySystemRole(ZakatRoles.AUDITOR_ROLE)
        nonReentrant
    {
        if (statementHash == bytes32(0)) revert ZeroHash();
        uint256 ledger = vault.totalBalanceIDR();
        emit BankReconciled(statementHash, bankBalanceIDR, ledger, bankBalanceIDR == ledger, msg.sender);
    }

    function proposeMaxDisbursement(uint256 newLimitIDR)
        external
        onlySystemRole(ZakatRoles.DEFAULT_ADMIN_ROLE)
        whenNotPaused
    {
        if (newLimitIDR == 0) revert ZeroAmount();
        pendingLimitIDR = newLimitIDR;
        pendingLimitEta = uint64(block.timestamp + TIMELOCK_DELAY);
        emit LimitProposed(newLimitIDR, pendingLimitEta);
    }

    function cancelMaxDisbursement() external onlySystemRole(ZakatRoles.DEFAULT_ADMIN_ROLE) {
        if (pendingLimitEta == 0) revert NoPendingProposal();
        emit LimitProposalCancelled(pendingLimitIDR);
        delete pendingLimitEta;
        delete pendingLimitIDR;
    }

    function executeMaxDisbursement() external onlySystemRole(ZakatRoles.DEFAULT_ADMIN_ROLE) whenNotPaused {
        uint64 eta = pendingLimitEta;
        if (eta == 0) revert NoPendingProposal();
        if (block.timestamp < eta) revert TimelockNotElapsed(eta);
        uint256 oldLimit = maxDisbursementIDR;
        maxDisbursementIDR = pendingLimitIDR;
        delete pendingLimitEta;
        delete pendingLimitIDR;
        emit LimitUpdated(oldLimit, maxDisbursementIDR);
    }
}
