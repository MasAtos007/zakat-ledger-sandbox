// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {MustahiqRegistry} from "../src/MustahiqRegistry.sol";
import {ZakatLedgerVault} from "../src/ZakatLedgerVault.sol";
import {ZakatDisbursementLog} from "../src/ZakatDisbursementLog.sol";
import {ZakatModule} from "../src/base/ZakatModule.sol";
import {ZakatRoles} from "../src/base/ZakatRoles.sol";
import {IMustahiqRegistry} from "../src/interfaces/IMustahiqRegistry.sol";

contract ZakatLedgerTest is Test {
    MustahiqRegistry registry;
    ZakatLedgerVault vault;
    ZakatDisbursementLog dlog;

    address admin = makeAddr("admin");
    address verifier = makeAddr("verifier");
    address bridge = makeAddr("bridge");
    address distributor = makeAddr("distributor");
    address auditor = makeAddr("auditor");

    bytes32 constant PROGRAM = keccak256("program-1");
    bytes32 constant BEN = keccak256("beneficiary-1");
    bytes32 constant SURVEY = keccak256("survey-1");
    bytes32 constant RECEIPT = keccak256("receipt-1");
    bytes32 constant BANKREF = keccak256("bankref-1");

    event BankReconciled(
        bytes32 indexed statementHash,
        uint256 bankBalanceIDR,
        uint256 ledgerBalanceIDR,
        bool matched,
        address indexed auditor
    );

    event MustahiqReinstated(
        bytes32 indexed beneficiaryIdHash,
        IMustahiqRegistry.Asnaf category,
        bytes32 verificationHash,
        uint64 validUntil
    );

    function setUp() public {
        vm.warp(1_800_000_000);
        registry = new MustahiqRegistry(7 days, admin, verifier, address(0), distributor, auditor);
        vault = new ZakatLedgerVault(address(registry), 7 days, 1250);
        dlog = new ZakatDisbursementLog(
            address(registry), address(vault), 7 days, 10_000_000, 25_000_000
        );

        vm.startPrank(admin);
        vault.setDisbursementLog(address(dlog));
        registry.grantRole(ZakatRoles.BRIDGE_RECORDER_ROLE, bridge);
        vm.stopPrank();

        vm.prank(admin);
        vault.createProgram(PROGRAM);
        _register(BEN, IMustahiqRegistry.Asnaf.Miskin);
    }

    function _register(bytes32 id, IMustahiqRegistry.Asnaf category) internal {
        vm.prank(verifier);
        registry.registerMustahiq(id, category, SURVEY, uint64(block.timestamp + 30 days), true);
    }

    function _deposit(uint256 amount, bytes32 receipt) internal {
        vm.prank(bridge);
        vault.recordZakat(PROGRAM, amount, receipt);
    }

    function _pay(bytes32 id, uint256 amount, bytes32 ref) internal {
        vm.prank(distributor);
        dlog.disburseToMustahiq(PROGRAM, id, amount, ref);
    }

    function test_DepositSplitDisburse() public {
        _deposit(1_000_000, RECEIPT);
        assertEq(vault.programBalanceIDR(PROGRAM), 875_000);
        assertEq(vault.amilAllocatedIDR(PROGRAM), 125_000);

        _pay(BEN, 500_000, BANKREF);
        assertEq(vault.programBalanceIDR(PROGRAM), 375_000);
        assertEq(vault.totalBalanceIDR(), 500_000);
        assertEq(dlog.disbursedByAsnaf(IMustahiqRegistry.Asnaf.Miskin), 500_000);
        assertEq(dlog.disbursedByProgram(PROGRAM), 500_000);
    }

    function test_AmilPaidOnlyFromAmilPool() public {
        _deposit(1_000_000, RECEIPT);
        bytes32 amil = keccak256("amil");
        _register(amil, IMustahiqRegistry.Asnaf.Amil);

        vm.expectRevert(abi.encodeWithSelector(ZakatLedgerVault.InsufficientBalance.selector, 125_000, 125_001));
        _pay(amil, 125_001, BANKREF);

        _pay(amil, 125_000, BANKREF);
        assertEq(vault.amilAllocatedIDR(PROGRAM), 0);
        assertEq(vault.programBalanceIDR(PROGRAM), 875_000);
    }

    bytes32 constant VENDOR = keccak256("vendor");

    function _activateVendor() internal {
        vm.prank(admin);
        dlog.proposeVendor(PROGRAM, VENDOR, IMustahiqRegistry.Asnaf.Fakir);
        vm.warp(block.timestamp + 7 days);
        vm.prank(admin);
        dlog.executeVendor(PROGRAM, VENDOR);
    }

    function _expectVendorRejected(uint256 amount, bytes32 ref) internal {
        vm.expectRevert(
            abi.encodeWithSelector(ZakatDisbursementLog.VendorNotWhitelisted.selector, PROGRAM, VENDOR)
        );
        vm.prank(distributor);
        dlog.disburseToVendor(PROGRAM, VENDOR, amount, ref);
    }

    function test_SetDisbursementLogOnlyOnce() public {
        vm.expectRevert(ZakatLedgerVault.AlreadyInitialized.selector);
        vm.prank(admin);
        vault.setDisbursementLog(address(0xBEEF));
        assertEq(vault.disbursementLog(), address(dlog));
    }

    function test_SetDisbursementLogGuards() public {
        ZakatLedgerVault fresh = new ZakatLedgerVault(address(registry), 7 days, 1250);

        vm.expectRevert(
            abi.encodeWithSelector(
                ZakatModule.Unauthorized.selector, distributor, ZakatRoles.DEFAULT_ADMIN_ROLE
            )
        );
        vm.prank(distributor);
        fresh.setDisbursementLog(address(dlog));

        vm.expectRevert(ZakatModule.ZeroAddress.selector);
        vm.prank(admin);
        fresh.setDisbursementLog(address(0));

        vm.expectRevert(ZakatLedgerVault.OnlyDisbursementLog.selector);
        vm.prank(address(0));
        fresh.debit(PROGRAM, 1, false);
    }

    function test_VendorRejectsAmil() public {
        vm.startPrank(admin);
        vm.expectRevert(ZakatDisbursementLog.InvalidVendorCategory.selector);
        dlog.setVendor(PROGRAM, VENDOR, IMustahiqRegistry.Asnaf.Amil, true);
        vm.expectRevert(ZakatDisbursementLog.InvalidVendorCategory.selector);
        dlog.proposeVendor(PROGRAM, VENDOR, IMustahiqRegistry.Asnaf.Amil);
        vm.stopPrank();
    }

    function test_VendorActivationNeedsTimelock() public {
        _deposit(1_000_000, RECEIPT);

        vm.startPrank(admin);
        vm.expectRevert(ZakatDisbursementLog.VendorTimelockRequired.selector);
        dlog.setVendor(PROGRAM, VENDOR, IMustahiqRegistry.Asnaf.Fakir, true);
        dlog.proposeVendor(PROGRAM, VENDOR, IMustahiqRegistry.Asnaf.Fakir);
        (, uint64 eta) = dlog.pendingVendors(PROGRAM, VENDOR);
        vm.warp(eta - 1);
        vm.expectRevert(abi.encodeWithSelector(ZakatModule.TimelockNotElapsed.selector, eta));
        dlog.executeVendor(PROGRAM, VENDOR);
        vm.stopPrank();

        _expectVendorRejected(100_000, BANKREF);

        vm.warp(eta);
        vm.prank(admin);
        dlog.executeVendor(PROGRAM, VENDOR);
        vm.prank(distributor);
        dlog.disburseToVendor(PROGRAM, VENDOR, 100_000, BANKREF);
        assertEq(dlog.disbursedByAsnaf(IMustahiqRegistry.Asnaf.Fakir), 100_000);
        assertEq(vault.amilAllocatedIDR(PROGRAM), 125_000);
    }

    function test_RevokeVendorIsInstantEvenWhenPaused() public {
        _deposit(1_000_000, RECEIPT);
        _activateVendor();

        vm.startPrank(admin);
        dlog.pause();
        dlog.revokeVendor(PROGRAM, VENDOR);
        dlog.unpause();
        vm.stopPrank();

        _expectVendorRejected(100_000, BANKREF);
    }

    function test_RevokeCancelsPendingProposal() public {
        vm.startPrank(admin);
        dlog.proposeVendor(PROGRAM, VENDOR, IMustahiqRegistry.Asnaf.Fakir);
        dlog.revokeVendor(PROGRAM, VENDOR);
        vm.warp(block.timestamp + 7 days);
        vm.expectRevert(ZakatModule.NoPendingProposal.selector);
        dlog.executeVendor(PROGRAM, VENDOR);
        vm.stopPrank();
    }

    function test_UpdateRejectsRevokedAndReinstateRestores() public {
        uint64 until = uint64(block.timestamp + 60 days);
        vm.startPrank(verifier);
        registry.revokeMustahiq(BEN);

        vm.expectRevert(abi.encodeWithSelector(MustahiqRegistry.MustahiqInactive.selector, BEN));
        registry.updateMustahiq(BEN, IMustahiqRegistry.Asnaf.Miskin, SURVEY, until, true);

        vm.expectEmit(true, false, false, true, address(registry));
        emit MustahiqReinstated(BEN, IMustahiqRegistry.Asnaf.Miskin, SURVEY, until);
        registry.reinstateMustahiq(BEN, IMustahiqRegistry.Asnaf.Miskin, SURVEY, until, true);
        vm.stopPrank();

        (bool ok,) = registry.isEligible(BEN);
        assertTrue(ok);
    }

    function test_RevertDuplicateReceipt() public {
        _deposit(1_000_000, RECEIPT);
        vm.expectRevert(abi.encodeWithSelector(ZakatLedgerVault.DuplicateReceipt.selector, RECEIPT));
        _deposit(1_000_000, RECEIPT);
    }

    function test_RevertDuplicateBankRef() public {
        _deposit(1_000_000, RECEIPT);
        _pay(BEN, 100_000, BANKREF);
        vm.expectRevert(abi.encodeWithSelector(ZakatDisbursementLog.DuplicateBankRef.selector, BANKREF));
        _pay(BEN, 100_000, BANKREF);
    }

    function test_RevertExpiredMustahiq() public {
        _deposit(1_000_000, RECEIPT);
        vm.warp(block.timestamp + 30 days + 1);
        vm.expectRevert(abi.encodeWithSelector(ZakatDisbursementLog.NotEligible.selector, BEN));
        _pay(BEN, 100_000, BANKREF);
    }

    function test_RevertRevokedMustahiq() public {
        _deposit(1_000_000, RECEIPT);
        vm.prank(verifier);
        registry.revokeMustahiq(BEN);
        vm.expectRevert(abi.encodeWithSelector(ZakatDisbursementLog.NotEligible.selector, BEN));
        _pay(BEN, 100_000, BANKREF);
    }

    function test_RoleSeparation() public {
        vm.expectRevert(
            abi.encodeWithSelector(ZakatModule.Unauthorized.selector, verifier, ZakatRoles.DISTRIBUTOR_ROLE)
        );
        vm.prank(verifier);
        dlog.disburseToMustahiq(PROGRAM, BEN, 1, BANKREF);

        vm.expectRevert(
            abi.encodeWithSelector(ZakatModule.Unauthorized.selector, verifier, ZakatRoles.BRIDGE_RECORDER_ROLE)
        );
        vm.prank(verifier);
        vault.recordZakat(PROGRAM, 1, RECEIPT);

        vm.expectRevert();
        vm.prank(distributor);
        registry.revokeMustahiq(BEN);

        vm.expectRevert(abi.encodeWithSelector(MustahiqRegistry.RoleConflict.selector, verifier));
        vm.prank(admin);
        registry.grantRole(ZakatRoles.DISTRIBUTOR_ROLE, verifier);
    }

    function test_AmilTimelock() public {
        vm.startPrank(admin);
        vault.proposeMaxAmilBps(1000);
        uint64 eta = vault.pendingAmilEta();
        vm.expectRevert(abi.encodeWithSelector(ZakatModule.TimelockNotElapsed.selector, eta));
        vault.executeMaxAmilBps();

        vm.warp(eta);
        vault.executeMaxAmilBps();
        assertEq(vault.maxAmilBps(), 1000);

        vm.expectRevert(abi.encodeWithSelector(ZakatLedgerVault.AmilBpsTooHigh.selector, 1251));
        vault.proposeMaxAmilBps(1251);
        vm.stopPrank();
    }

    function test_DisbursementLimitAndTimelock() public {
        _deposit(100_000_000, RECEIPT);
        vm.expectRevert(
            abi.encodeWithSelector(ZakatDisbursementLog.LimitExceeded.selector, 10_000_000, 10_000_001)
        );
        _pay(BEN, 10_000_001, BANKREF);

        vm.prank(admin);
        dlog.proposeMaxDisbursement(20_000_000);
        vm.warp(block.timestamp + 7 days);
        vm.prank(admin);
        dlog.executeMaxDisbursement();
        _pay(BEN, 10_000_001, BANKREF);
    }

    function test_AuditorReconciliationDoesNotChangeBalances() public {
        _deposit(1_000_000, RECEIPT);
        bytes32 statement = keccak256("statement");

        vm.expectEmit(true, true, false, true, address(dlog));
        emit BankReconciled(statement, 999_000, 1_000_000, false, auditor);
        vm.prank(auditor);
        dlog.logBankReconciliation(999_000, statement);

        assertEq(vault.totalBalanceIDR(), 1_000_000);
        assertEq(vault.programBalanceIDR(PROGRAM), 875_000);
    }

    function test_PauseBlocksDeposit() public {
        vm.prank(admin);
        vault.pause();
        vm.expectRevert();
        _deposit(1_000, RECEIPT);
    }

    function testFuzz_SplitConservesAmount(uint128 amount) public {
        vm.assume(amount > 0);
        _deposit(amount, RECEIPT);
        assertEq(vault.programBalanceIDR(PROGRAM) + vault.amilAllocatedIDR(PROGRAM), amount);
        assertLe(vault.amilAllocatedIDR(PROGRAM), uint256(amount) / 8);
    }

    function _nextDay() internal {
        vm.warp((block.timestamp / 1 days + 1) * 1 days);
    }

    function _expectDailyExceeded(uint256 limit, uint256 used, uint256 requested) internal {
        vm.expectRevert(
            abi.encodeWithSelector(ZakatDisbursementLog.DailyLimitExceeded.selector, limit, used, requested)
        );
    }

    function test_DailyLimitBlocksSplitPaymentsAndResets() public {
        _deposit(100_000_000, RECEIPT);
        _nextDay();
        uint64 day = uint64(block.timestamp / 1 days);

        _pay(BEN, 10_000_000, keccak256("a"));
        _pay(BEN, 10_000_000, keccak256("b"));
        _pay(BEN, 5_000_000, keccak256("c")); // tepat di batas
        assertEq(dlog.dailyDisbursedIDR(day), 25_000_000);

        _expectDailyExceeded(25_000_000, 25_000_000, 1);
        _pay(BEN, 1, keccak256("d"));
        assertFalse(dlog.usedBankRefHash(keccak256("d")));

        _nextDay();
        _pay(BEN, 1, keccak256("d"));
        assertEq(dlog.dailyDisbursedIDR(day + 1), 1);
    }

    function test_DailyLimitCoversVendorAndAllPrograms() public {
        bytes32 other = keccak256("program-2");
        vm.prank(admin);
        vault.createProgram(other);
        _deposit(100_000_000, RECEIPT);
        vm.prank(bridge);
        vault.recordZakat(other, 100_000_000, keccak256("receipt-2"));
        _activateVendor();

        _pay(BEN, 10_000_000, keccak256("a"));
        vm.prank(distributor);
        dlog.disburseToVendor(PROGRAM, VENDOR, 10_000_000, keccak256("b"));

        _expectDailyExceeded(25_000_000, 20_000_000, 6_000_000);
        vm.prank(distributor);
        dlog.disburseToMustahiq(other, BEN, 6_000_000, keccak256("c"));
    }

    function test_DailyLimitTimelockAndCancel() public {
        vm.startPrank(admin);
        dlog.proposeDailyLimit(40_000_000);
        uint64 eta = dlog.pendingDailyLimitEta();
        vm.expectRevert(abi.encodeWithSelector(ZakatModule.TimelockNotElapsed.selector, eta));
        dlog.executeDailyLimit();
        vm.warp(eta);
        dlog.executeDailyLimit();
        assertEq(dlog.dailyLimitIDR(), 40_000_000);

        dlog.proposeDailyLimit(50_000_000);
        dlog.cancelDailyLimit();
        vm.expectRevert(ZakatModule.NoPendingProposal.selector);
        dlog.executeDailyLimit();
        vm.stopPrank();
        assertEq(dlog.dailyLimitIDR(), 40_000_000);
    }

    function test_DailyLimitOnlyAdmin() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                ZakatModule.Unauthorized.selector, distributor, ZakatRoles.DEFAULT_ADMIN_ROLE
            )
        );
        vm.prank(distributor);
        dlog.proposeDailyLimit(1);
    }

    function test_ConstructorRejectsDailyBelowTxLimit() public {
        vm.expectRevert(ZakatDisbursementLog.DailyLimitBelowTxLimit.selector);
        new ZakatDisbursementLog(address(registry), address(vault), 7 days, 10, 9);
    }

    function test_ReinstateRequiresSurvey() public {
        uint64 until = uint64(block.timestamp + 60 days);
        vm.startPrank(verifier);
        registry.revokeMustahiq(BEN);
        vm.expectRevert(MustahiqRegistry.SurveyNotVerified.selector);
        registry.reinstateMustahiq(BEN, IMustahiqRegistry.Asnaf.Miskin, SURVEY, until, false);
        vm.stopPrank();

        assertFalse(registry.getMustahiq(BEN).active);
    }

    function test_DraftIsNotEligibleUntilSurveyed() public {
        bytes32 draft = keccak256("draft");
        uint64 until = uint64(block.timestamp + 60 days);

        vm.startPrank(verifier);
        registry.registerMustahiq(draft, IMustahiqRegistry.Asnaf.Fakir, SURVEY, until, false);
        (bool ok,) = registry.isEligible(draft);
        assertFalse(ok);

        registry.updateMustahiq(draft, IMustahiqRegistry.Asnaf.Fakir, SURVEY, until, true);
        (ok,) = registry.isEligible(draft);
        assertTrue(ok);

        registry.updateMustahiq(draft, IMustahiqRegistry.Asnaf.Fakir, SURVEY, until, false);
        (ok,) = registry.isEligible(draft);
        assertFalse(ok);
        vm.stopPrank();
    }
}
