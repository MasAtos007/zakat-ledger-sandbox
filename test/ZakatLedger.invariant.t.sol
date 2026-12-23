// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {MustahiqRegistry} from "../src/MustahiqRegistry.sol";
import {ZakatLedgerVault} from "../src/ZakatLedgerVault.sol";
import {ZakatDisbursementLog} from "../src/ZakatDisbursementLog.sol";
import {IMustahiqRegistry} from "../src/interfaces/IMustahiqRegistry.sol";

contract ZakatHandler is Test {
    ZakatLedgerVault public immutable vault;
    ZakatDisbursementLog public immutable dlog;

    address immutable admin;
    address immutable bridge;
    address immutable distributor;

    bytes32 public constant MISKIN = keccak256("miskin");
    bytes32 public constant AMIL = keccak256("amil");

    bytes32[3] public programs;
    uint256 public ghostDeposited;
    uint256 public ghostDisbursed;
    uint256 private nonce;

    MustahiqRegistry public immutable registry;
    address immutable verifier;
    bytes32 public constant CHURN = keccak256("churn"); // mustahik yang dicabut dan diaktifkan acak
    bool public ghostRevoked;
    uint64[] public touchedDays;
    mapping(uint64 => uint256) public ghostDaily;

    constructor(
        ZakatLedgerVault vault_,
        ZakatDisbursementLog dlog_,
        address admin_,
        address bridge_,
        address distributor_,
        bytes32[3] memory programs_
    ) {
        vault = vault_;
        dlog = dlog_;
        admin = admin_;
        bridge = bridge_;
        distributor = distributor_;
        programs = programs_;
        registry = MustahiqRegistry(address(vault_.accessRegistry()));
        verifier = makeAddr("verifier");
    }

    function touchedDaysLength() external view returns (uint256) {
        return touchedDays.length;
    }

    function nextDay() external {
        vm.warp(block.timestamp + 1 days);
    }

    function churnMustahiq(uint256 action, bool surveyed) external {
        bool active = registry.getMustahiq(CHURN).active;
        IMustahiqRegistry.Asnaf cat = IMustahiqRegistry.Asnaf.Fakir;
        bytes32 survey = keccak256("survey");
        action %= 3;

        if (action == 0) {
            vm.prank(verifier);
            registry.revokeMustahiq(CHURN);
            ghostRevoked = true;
        } else if (action == 1) {
            if (!active) {
                vm.expectRevert(abi.encodeWithSelector(MustahiqRegistry.MustahiqInactive.selector, CHURN));
            }
            vm.prank(verifier);
            registry.updateMustahiq(CHURN, cat, survey, type(uint64).max, surveyed);
        } else if (!active) {
            if (!surveyed) vm.expectRevert(MustahiqRegistry.SurveyNotVerified.selector);
            vm.prank(verifier);
            registry.reinstateMustahiq(CHURN, cat, survey, type(uint64).max, surveyed);
            if (surveyed) ghostRevoked = false;
        }
    }

    function deposit(uint256 programSeed, uint256 amount) external {
        bytes32 p = programs[programSeed % 3];
        amount = bound(amount, 1, 1e15);
        bytes32 receipt = keccak256(abi.encode("receipt", ++nonce));
        vm.prank(bridge);
        vault.recordZakat(p, amount, receipt);
        ghostDeposited += amount;
    }

    function disburseMiskin(uint256 programSeed, uint256 amount) external {
        bytes32 p = programs[programSeed % 3];
        _disburse(p, MISKIN, amount, vault.programBalanceIDR(p));
    }

    function disburseAmil(uint256 programSeed, uint256 amount) external {
        bytes32 p = programs[programSeed % 3];
        _disburse(p, AMIL, amount, vault.amilAllocatedIDR(p));
    }

    function changeAmilBps(uint256 bps) external {
        uint16 newBps = uint16(bound(bps, 0, 1250));
        vm.startPrank(admin);
        vault.proposeMaxAmilBps(newBps);
        vm.warp(block.timestamp + 7 days);
        vault.executeMaxAmilBps();
        vm.stopPrank();
    }

    function _disburse(bytes32 p, bytes32 recipient, uint256 amount, uint256 available) private {
        if (available == 0) return;
        amount = _boundAmount(amount, available);
        uint64 day = uint64(block.timestamp / 1 days);
        uint256 used = ghostDaily[day];
        bool over = used + amount > dlog.dailyLimitIDR();
        bytes32 ref = keccak256(abi.encode("bankref", ++nonce));

        if (over) _expectDailyRevert(used, amount);
        vm.prank(distributor);
        dlog.disburseToMustahiq(p, recipient, amount, ref);
        if (over) return;

        if (used == 0) touchedDays.push(day);
        ghostDaily[day] = used + amount;
        ghostDisbursed += amount;
    }

    function _boundAmount(uint256 amount, uint256 available) private view returns (uint256) {
        uint256 txLimit = dlog.maxDisbursementIDR();
        return bound(amount, 1, available < txLimit ? available : txLimit);
    }

    function _expectDailyRevert(uint256 used, uint256 amount) private {
        uint256 limit = dlog.dailyLimitIDR();
        vm.expectRevert(
            abi.encodeWithSelector(ZakatDisbursementLog.DailyLimitExceeded.selector, limit, used, amount)
        );
    }
}

contract ZakatLedgerInvariantTest is Test {
    ZakatLedgerVault vault;
    ZakatDisbursementLog dlog;
    MustahiqRegistry registry;
    ZakatHandler handler;

    address admin = makeAddr("admin");
    address verifier = makeAddr("verifier");
    address bridge = makeAddr("bridge");
    address distributor = makeAddr("distributor");
    address auditor = makeAddr("auditor");

    bytes32[3] programs = [keccak256("p1"), keccak256("p2"), keccak256("p3")];

    function setUp() public {
        registry =
            new MustahiqRegistry(7 days, admin, verifier, bridge, distributor, auditor);
        vault = new ZakatLedgerVault(address(registry), 7 days, 1250);
        // Batas kecil relatif terhadap setoran agar penolakan harian sering terpicu.
        dlog = new ZakatDisbursementLog(address(registry), address(vault), 7 days, 1e14, 3e14);

        vm.startPrank(admin);
        vault.setDisbursementLog(address(dlog));
        for (uint256 i; i < 3; ++i) {
            vault.createProgram(programs[i]);
        }
        vm.stopPrank();

        handler = new ZakatHandler(vault, dlog, admin, bridge, distributor, programs);

        bytes32 miskin = handler.MISKIN();
        bytes32 amil = handler.AMIL();
        bytes32 churn = handler.CHURN();
        bytes32 survey = keccak256("survey");
        vm.startPrank(verifier);
        registry.registerMustahiq(miskin, IMustahiqRegistry.Asnaf.Miskin, survey, type(uint64).max, true);
        registry.registerMustahiq(amil, IMustahiqRegistry.Asnaf.Amil, survey, type(uint64).max, true);
        registry.registerMustahiq(
            churn, IMustahiqRegistry.Asnaf.Fakir, survey, type(uint64).max, true
        );
        vm.stopPrank();

        bytes4[] memory selectors = new bytes4[](6);
        selectors[0] = ZakatHandler.deposit.selector;
        selectors[1] = ZakatHandler.disburseMiskin.selector;
        selectors[2] = ZakatHandler.disburseAmil.selector;
        selectors[3] = ZakatHandler.changeAmilBps.selector;
        selectors[4] = ZakatHandler.nextDay.selector;
        selectors[5] = ZakatHandler.churnMustahiq.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
        targetContract(address(handler));
    }

    function invariant_SumOfProgramsEqualsTotal() public view {
        uint256 sum;
        for (uint256 i; i < 3; ++i) {
            sum += vault.programBalanceIDR(programs[i]) + vault.amilAllocatedIDR(programs[i]);
        }
        assertEq(sum, vault.totalBalanceIDR());
    }

    function invariant_TotalEqualsDepositsMinusDisbursements() public view {
        assertEq(vault.totalBalanceIDR(), handler.ghostDeposited() - handler.ghostDisbursed());
    }

    function invariant_DailyTotalsMatchAndStayWithinLimit() public view {
        uint256 sum;
        uint256 n = handler.touchedDaysLength();
        for (uint256 i; i < n; ++i) {
            uint64 day = handler.touchedDays(i);
            uint256 onChain = dlog.dailyDisbursedIDR(day);
            assertEq(onChain, handler.ghostDaily(day));
            assertLe(onChain, dlog.dailyLimitIDR());
            sum += onChain;
        }
        assertEq(sum, handler.ghostDisbursed());
    }

    function invariant_UnsurveyedOrRevokedNeverEligible() public view {
        bytes32 id = handler.CHURN();
        (bool ok,) = registry.isEligible(id);
        IMustahiqRegistry.Mustahiq memory m = registry.getMustahiq(id);
        if (!m.surveyVerified || handler.ghostRevoked()) assertFalse(ok);
        if (handler.ghostRevoked()) assertFalse(m.active);
    }
}
