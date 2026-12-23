// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ZakatModule} from "./base/ZakatModule.sol";
import {ZakatRoles} from "./base/ZakatRoles.sol";
import {IZakatLedgerVault} from "./interfaces/IZakatLedgerVault.sol";

/// @notice Buku besar saldo zakat (rupiah bulat). Tidak memegang token atau koin.
contract ZakatLedgerVault is IZakatLedgerVault, ZakatModule {
    uint16 public constant MAX_AMIL_BPS = 1250;
    uint256 private constant BPS = 10_000;

    uint256 public immutable TIMELOCK_DELAY;
    address public disbursementLog;

    uint16 public maxAmilBps;
    uint16 public pendingAmilBps;
    uint64 public pendingAmilEta;

    mapping(bytes32 => bool) public programExists;
    mapping(bytes32 => uint256) public programBalanceIDR;
    mapping(bytes32 => uint256) public amilAllocatedIDR;
    mapping(bytes32 => bool) public processedReceipts;
    uint256 public totalBalanceIDR;

    error ProgramAlreadyExists(bytes32 programId);
    error UnknownProgram(bytes32 programId);
    error DuplicateReceipt(bytes32 receiptId);
    error AmilBpsTooHigh(uint16 bps);
    error OnlyDisbursementLog();
    error AlreadyInitialized();
    error InsufficientBalance(uint256 available, uint256 requested);

    event DisbursementLogSet(address indexed disbursementLog);
    event ProgramCreated(bytes32 indexed programId);
    event ZakatRecorded(bytes32 indexed programId, bytes32 indexed receiptId, uint256 grossIDR, uint256 netIDR);
    event AmilShareAllocated(bytes32 indexed programId, bytes32 indexed receiptId, uint256 amilIDR);
    event MaxAmilProposed(uint16 newBps, uint64 eta);
    event MaxAmilProposalCancelled(uint16 bps);
    event MaxAmilUpdated(uint16 oldBps, uint16 newBps);

    constructor(address registry_, uint256 delay_, uint16 initialBps) ZakatModule(registry_) {
        if (delay_ < 2 days || delay_ > 30 days) revert InvalidDelay();
        if (initialBps > MAX_AMIL_BPS) revert AmilBpsTooHigh(initialBps);
        TIMELOCK_DELAY = delay_;
        maxAmilBps = initialBps;
    }

    /// @notice Hanya sekali. Alamat tidak dapat diganti setelahnya.
    function setDisbursementLog(address disbursementLog_)
        external
        onlySystemRole(ZakatRoles.DEFAULT_ADMIN_ROLE)
    {
        if (disbursementLog != address(0)) revert AlreadyInitialized();
        if (disbursementLog_ == address(0)) revert ZeroAddress();
        disbursementLog = disbursementLog_;
        emit DisbursementLogSet(disbursementLog_);
    }

    function createProgram(bytes32 programId)
        external
        onlySystemRole(ZakatRoles.DEFAULT_ADMIN_ROLE)
        whenNotPaused
    {
        if (programId == bytes32(0)) revert ZeroHash();
        if (programExists[programId]) revert ProgramAlreadyExists(programId);
        programExists[programId] = true;
        emit ProgramCreated(programId);
    }

    /// @notice Catat setoran yang SUDAH terkonfirmasi masuk rekening bank.
    function recordZakat(bytes32 programId, uint256 amountIDR, bytes32 receiptId)
        external
        onlySystemRole(ZakatRoles.BRIDGE_RECORDER_ROLE)
        whenNotPaused
        nonReentrant
    {
        if (receiptId == bytes32(0)) revert ZeroHash();
        if (amountIDR == 0) revert ZeroAmount();
        if (!programExists[programId]) revert UnknownProgram(programId);
        if (processedReceipts[receiptId]) revert DuplicateReceipt(receiptId);

        // Pembulatan ke bawah: sisa pecahan menjadi hak mustahik.
        uint256 amil = (amountIDR * maxAmilBps) / BPS;
        uint256 net = amountIDR - amil;

        processedReceipts[receiptId] = true;
        programBalanceIDR[programId] += net;
        amilAllocatedIDR[programId] += amil;
        totalBalanceIDR += amountIDR;

        emit ZakatRecorded(programId, receiptId, amountIDR, net);
        emit AmilShareAllocated(programId, receiptId, amil);
    }

    function debit(bytes32 programId, uint256 amountIDR, bool fromAmil) external whenNotPaused nonReentrant {
        if (disbursementLog == address(0) || msg.sender != disbursementLog) revert OnlyDisbursementLog();
        uint256 available = fromAmil ? amilAllocatedIDR[programId] : programBalanceIDR[programId];
        if (amountIDR > available) revert InsufficientBalance(available, amountIDR);
        if (fromAmil) amilAllocatedIDR[programId] = available - amountIDR;
        else programBalanceIDR[programId] = available - amountIDR;
        totalBalanceIDR -= amountIDR;
    }

    function proposeMaxAmilBps(uint16 newBps)
        external
        onlySystemRole(ZakatRoles.DEFAULT_ADMIN_ROLE)
        whenNotPaused
    {
        if (newBps > MAX_AMIL_BPS) revert AmilBpsTooHigh(newBps);
        pendingAmilBps = newBps;
        pendingAmilEta = uint64(block.timestamp + TIMELOCK_DELAY);
        emit MaxAmilProposed(newBps, pendingAmilEta);
    }

    function cancelMaxAmilBps() external onlySystemRole(ZakatRoles.DEFAULT_ADMIN_ROLE) {
        if (pendingAmilEta == 0) revert NoPendingProposal();
        emit MaxAmilProposalCancelled(pendingAmilBps);
        delete pendingAmilEta;
        delete pendingAmilBps;
    }

    function executeMaxAmilBps() external onlySystemRole(ZakatRoles.DEFAULT_ADMIN_ROLE) whenNotPaused {
        uint64 eta = pendingAmilEta;
        if (eta == 0) revert NoPendingProposal();
        if (block.timestamp < eta) revert TimelockNotElapsed(eta);
        uint16 oldBps = maxAmilBps;
        maxAmilBps = pendingAmilBps;
        delete pendingAmilEta;
        delete pendingAmilBps;
        emit MaxAmilUpdated(oldBps, maxAmilBps);
    }
}
