// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @notice Multisig M-of-N untuk zakat-ledger.
/// @dev Setiap perubahan pemilik atau kuorum membatalkan SEMUA usulan lama yang belum dieksekusi,
///      sehingga persetujuan dari kunci yang sudah dikeluarkan tidak pernah ikut dihitung.
contract MultisigZakat {
    struct TxProposal {
        address to;
        uint256 value;
        bytes data;
        bool executed;
        uint256 confirmations;
    }

    address[] private _owners;
    mapping(address => bool) public isOwner;
    mapping(uint256 => mapping(address => bool)) public isConfirmed;
    TxProposal[] private _txs;
    uint256 public threshold;
    /// @notice Usulan dengan txId di bawah nilai ini sudah hangus.
    uint256 public staleBefore;
    bool private locked;

    event OwnerReplaced(address indexed oldOwner, address indexed newOwner);
    event OwnerAdded(address indexed owner);
    event OwnerRemoved(address indexed owner);
    event ThresholdChanged(uint256 threshold);
    event TxSubmitted(uint256 indexed txId, address indexed owner, address indexed to, uint256 value, bytes data);
    event TxConfirmed(uint256 indexed txId, address indexed owner);
    event TxRevoked(uint256 indexed txId, address indexed owner);
    event TxExecuted(uint256 indexed txId, address indexed owner);

    modifier onlyOwner() {
        require(isOwner[msg.sender], "Not owner");
        _;
    }

    modifier onlySelf() {
        require(msg.sender == address(this), "Only multisig");
        _;
    }

    modifier pending(uint256 txId) {
        require(txId < _txs.length, "Unknown tx");
        require(!_txs[txId].executed, "Already executed");
        require(txId >= staleBefore, "Stale tx");
        _;
    }

    constructor(address[] memory owners_, uint256 threshold_) {
        require(owners_.length >= 2, "Min 2 owners");
        require(threshold_ >= 2 && threshold_ <= owners_.length, "Bad threshold");
        for (uint256 i; i < owners_.length; ++i) {
            _add(owners_[i]);
        }
        threshold = threshold_;
    }

    receive() external payable {}

    function submitTransaction(address to, uint256 value, bytes calldata data)
        external
        onlyOwner
        returns (uint256 txId)
    {
        require(to != address(0), "Zero target");
        txId = _txs.length;
        _txs.push(TxProposal(to, value, data, false, 1));
        isConfirmed[txId][msg.sender] = true;
        emit TxSubmitted(txId, msg.sender, to, value, data);
        emit TxConfirmed(txId, msg.sender);
    }

    function confirmTransaction(uint256 txId) external onlyOwner pending(txId) {
        require(!isConfirmed[txId][msg.sender], "Already confirmed");
        isConfirmed[txId][msg.sender] = true;
        _txs[txId].confirmations += 1;
        emit TxConfirmed(txId, msg.sender);
    }

    function revokeConfirmation(uint256 txId) external onlyOwner pending(txId) {
        require(isConfirmed[txId][msg.sender], "Not confirmed");
        isConfirmed[txId][msg.sender] = false;
        _txs[txId].confirmations -= 1;
        emit TxRevoked(txId, msg.sender);
    }

    function executeTransaction(uint256 txId) external onlyOwner pending(txId) {
        require(!locked, "Reentrancy");
        TxProposal storage t = _txs[txId];
        require(t.confirmations >= threshold, "Not enough confirmations");

        locked = true;
        t.executed = true;
        (bool ok, bytes memory ret) = t.to.call{value: t.value}(t.data);
        if (!ok) {
            // Teruskan pesan error asli dari kontrak tujuan.
            if (ret.length == 0) revert("Call failed");
            assembly {
                revert(add(ret, 32), mload(ret))
            }
        }
        locked = false;
        emit TxExecuted(txId, msg.sender);
    }

    function replaceOwner(address oldOwner, address newOwner) external onlySelf {
        _remove(oldOwner);
        _add(newOwner);
        staleBefore = _txs.length;
        emit OwnerReplaced(oldOwner, newOwner);
    }

    function addOwner(address newOwner, uint256 newThreshold) external onlySelf {
        _add(newOwner);
        emit OwnerAdded(newOwner);
        _setThreshold(newThreshold);
    }

    function removeOwner(address ownerToRemove, uint256 newThreshold) external onlySelf {
        _remove(ownerToRemove);
        emit OwnerRemoved(ownerToRemove);
        _setThreshold(newThreshold);
    }

    function changeThreshold(uint256 newThreshold) external onlySelf {
        _setThreshold(newThreshold);
    }

    function getOwners() external view returns (address[] memory) {
        return _owners;
    }

    function getTransactionCount() external view returns (uint256) {
        return _txs.length;
    }

    function getTransaction(uint256 txId) external view returns (TxProposal memory) {
        require(txId < _txs.length, "Unknown tx");
        return _txs[txId];
    }

    function _add(address owner) private {
        require(owner != address(0) && owner != address(this), "Bad owner");
        require(!isOwner[owner], "Duplicate owner");
        isOwner[owner] = true;
        _owners.push(owner);
    }

    function _remove(address owner) private {
        require(isOwner[owner], "Not owner");
        isOwner[owner] = false;
        for (uint256 i; i < _owners.length; ++i) {
            if (_owners[i] == owner) {
                _owners[i] = _owners[_owners.length - 1];
                _owners.pop();
                return;
            }
        }
    }

    function _setThreshold(uint256 newThreshold) private {
        require(newThreshold >= 2 && newThreshold <= _owners.length, "Bad threshold");
        threshold = newThreshold;
        staleBefore = _txs.length;
        emit ThresholdChanged(newThreshold);
    }
}
