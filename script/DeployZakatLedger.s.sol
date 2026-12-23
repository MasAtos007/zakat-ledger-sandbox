// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console2} from "forge-std/Script.sol";
import {MustahiqRegistry} from "../src/MustahiqRegistry.sol";
import {ZakatLedgerVault} from "../src/ZakatLedgerVault.sol";
import {ZakatDisbursementLog} from "../src/ZakatDisbursementLog.sol";

contract DeployZakatLedger is Script {
    struct Config {
        address admin;
        address verifier;
        address bridge;
        address distributor;
        address auditor;
        uint256 delay;
        uint256 amilBps;
        uint256 limit;
        uint256 dailyLimit;
    }

    function _loadConfig() private returns (Config memory c) {
        c.admin = vm.envAddress("ADMIN_MULTISIG");
        c.verifier = vm.envAddress("VERIFIER_ADDRESS");
        c.bridge = vm.envAddress("BRIDGE_RECORDER_ADDRESS");
        c.distributor = vm.envAddress("DISTRIBUTOR_MULTISIG");
        c.auditor = vm.envAddress("AUDITOR_ADDRESS");
        c.delay = vm.envOr("TIMELOCK_DELAY", uint256(7 days));
        c.amilBps = vm.envOr("INITIAL_MAX_AMIL_BPS", uint256(1250));
        c.limit = vm.envUint("INITIAL_MAX_DISBURSEMENT_IDR");
        c.dailyLimit = vm.envUint("INITIAL_DAILY_LIMIT_IDR");

        require(c.amilBps <= 1250, "amil > 12,5%");
        require(c.delay >= 2 days && c.delay <= 30 days, "delay di luar rentang");
        require(c.limit > 0 && c.dailyLimit >= c.limit, "batas harian < batas transaksi");
        if (!vm.envOr("ALLOW_EOA_MULTISIG", false)) {
            require(c.admin.code.length > 0, "admin bukan kontrak multisig");
            require(c.distributor.code.length > 0, "distributor bukan kontrak multisig");
        }
    }

    function run() external {
        require(block.chainid == vm.envOr("EXPECTED_CHAIN_ID", uint256(97453)), "chainId salah");
        Config memory c = _loadConfig();

        vm.startBroadcast();
        (, address deployer,) = vm.readCallers();

        // Bridge sengaja address(0): perannya dibuka setelah deploy diverifikasi.
        MustahiqRegistry registry = new MustahiqRegistry(
            uint48(c.delay), c.admin, c.verifier, address(0), c.distributor, c.auditor
        );
        ZakatLedgerVault vault = new ZakatLedgerVault(address(registry), c.delay, uint16(c.amilBps));
        ZakatDisbursementLog dlog = new ZakatDisbursementLog(
            address(registry), address(vault), c.delay, c.limit, c.dailyLimit
        );

        bool deployerIsAdmin = deployer == c.admin;
        if (deployerIsAdmin) vault.setDisbursementLog(address(dlog));
        vm.stopBroadcast();

        console2.log("MustahiqRegistry    ", address(registry));
        console2.log("ZakatLedgerVault    ", address(vault));
        console2.log("ZakatDisbursementLog", address(dlog));

        if (!deployerIsAdmin) {
            console2.log("");
            console2.log("WAJIB: ajukan transaksi ini dari ADMIN_MULTISIG", c.admin);
            console2.log("  to    (ZakatLedgerVault):", address(vault));
            console2.log("  value: 0");
            console2.log("  fungsi: setDisbursementLog(address)", address(dlog));
            console2.log("  data:");
            console2.logBytes(abi.encodeCall(vault.setDisbursementLog, (address(dlog))));
        }

        console2.log("");
        console2.log("SETELAH verifikasi CHECKLIST.md, buka peran bridge dari ADMIN_MULTISIG:");
        console2.log("  to    (MustahiqRegistry):", address(registry));
        console2.log("  value: 0");
        console2.log("  data:");
        console2.logBytes(
            abi.encodeCall(registry.grantRole, (keccak256("BRIDGE_RECORDER_ROLE"), c.bridge))
        );
    }
}
