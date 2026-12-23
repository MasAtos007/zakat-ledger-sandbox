// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IZakatLedgerVault {
    function disbursementLog() external view returns (address);
    function setDisbursementLog(address disbursementLog_) external;
    function programExists(bytes32 programId) external view returns (bool);
    function totalBalanceIDR() external view returns (uint256);
    function debit(bytes32 programId, uint256 amountIDR, bool fromAmil) external;
}
