// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../src/MultisigZakat.sol";

contract DummyTarget {
    uint256 public lastValue;
    error CustomBoom(uint256 code);

    function setValue(uint256 v) external payable {
        lastValue = v;
    }

    function revertString() external pure {
        revert("Target gagal");
    }

    function revertCustom(uint256 code) external pure {
        revert CustomBoom(code);
    }
}

contract ReentrantTarget {
    MultisigZakat public immutable ms;
    uint256 public attackTxId;

    constructor(MultisigZakat ms_) {
        ms = ms_;
    }

    function setAttackTx(uint256 id) external {
        attackTxId = id;
    }

    function trigger() external {
        ms.executeTransaction(attackTxId);
    }
}

contract MultisigZakatTest is Test {
    address o1 = address(0x101);
    address o2 = address(0x102);
    address o3 = address(0x103);
    address o4 = address(0x104);
    address outsider = address(0x999);

    MultisigZakat ms;
    DummyTarget target;

    function _threeOwners() internal view returns (address[] memory arr) {
        arr = new address[](3);
        arr[0] = o1;
        arr[1] = o2;
        arr[2] = o3;
    }

    function setUp() public {
        ms = new MultisigZakat(_threeOwners(), 2);
        target = new DummyTarget();
    }

    function testConstructorValidation() public {
        address[] memory one = new address[](1);
        one[0] = o1;
        vm.expectRevert("Min 2 owners");
        new MultisigZakat(one, 2);

        address[] memory three = _threeOwners();
        vm.expectRevert("Bad threshold");
        new MultisigZakat(three, 1);

        vm.expectRevert("Bad threshold");
        new MultisigZakat(three, 4);

        three[2] = address(0);
        vm.expectRevert("Bad owner");
        new MultisigZakat(three, 2);

        three[2] = o1;
        vm.expectRevert("Duplicate owner");
        new MultisigZakat(three, 2);
    }

    function testSubmitConfirmRevokeAndExecute() public {
        bytes memory data = abi.encodeCall(DummyTarget.setValue, (777));

        vm.prank(o1);
        uint256 txId = ms.submitTransaction(address(target), 0, data);

        vm.expectRevert("Already confirmed");
        vm.prank(o1);
        ms.confirmTransaction(txId);

        vm.expectRevert("Not enough confirmations");
        vm.prank(o1);
        ms.executeTransaction(txId);

        vm.prank(o2);
        ms.confirmTransaction(txId);

        vm.prank(o2);
        ms.revokeConfirmation(txId);

        vm.expectRevert("Not enough confirmations");
        vm.prank(o1);
        ms.executeTransaction(txId);

        vm.prank(o3);
        ms.confirmTransaction(txId);

        vm.prank(o1);
        ms.executeTransaction(txId);

        assertEq(target.lastValue(), 777);
    }

    function testOnlyOwnerGuard() public {
        vm.expectRevert("Not owner");
        vm.prank(outsider);
        ms.submitTransaction(address(target), 0, "");
    }

    function testOnlySelfManagement() public {
        vm.expectRevert("Only multisig");
        vm.prank(o1);
        ms.replaceOwner(o3, o4);

        vm.expectRevert("Only multisig");
        vm.prank(o1);
        ms.addOwner(o4, 2);

        vm.expectRevert("Only multisig");
        vm.prank(o1);
        ms.removeOwner(o3, 2);

        vm.expectRevert("Only multisig");
        vm.prank(o1);
        ms.changeThreshold(3);
    }

    function testReplaceOwnerMakesOldTxStale() public {
        bytes memory pendingData = abi.encodeCall(DummyTarget.setValue, (111));
        vm.prank(o1);
        uint256 oldTx = ms.submitTransaction(address(target), 0, pendingData);

        bytes memory replaceData = abi.encodeCall(MultisigZakat.replaceOwner, (o3, o4));
        vm.prank(o1);
        uint256 replaceTx = ms.submitTransaction(address(ms), 0, replaceData);
        vm.prank(o2);
        ms.confirmTransaction(replaceTx);
        vm.prank(o1);
        ms.executeTransaction(replaceTx);

        assertFalse(ms.isOwner(o3));
        assertTrue(ms.isOwner(o4));

        vm.expectRevert("Stale tx");
        vm.prank(o2);
        ms.confirmTransaction(oldTx);
    }

    function testReentrancyBlockedAndRevertBubbled() public {
        ReentrantTarget atk = new ReentrantTarget(ms);
        bytes memory callAtk = abi.encodeCall(ReentrantTarget.trigger, ());

        vm.prank(o1);
        uint256 txId = ms.submitTransaction(address(atk), 0, callAtk);
        atk.setAttackTx(txId);
        vm.prank(o2);
        ms.confirmTransaction(txId);

        vm.expectRevert("Already executed");
        vm.prank(o1);
        ms.executeTransaction(txId);

        vm.prank(o1);
        uint256 strTx = ms.submitTransaction(
            address(target),
            0,
            abi.encodeCall(DummyTarget.revertString, ())
        );
        vm.prank(o2);
        ms.confirmTransaction(strTx);
        vm.expectRevert("Target gagal");
        vm.prank(o1);
        ms.executeTransaction(strTx);

        vm.prank(o1);
        uint256 customTx = ms.submitTransaction(
            address(target),
            0,
            abi.encodeCall(DummyTarget.revertCustom, (42))
        );
        vm.prank(o2);
        ms.confirmTransaction(customTx);
        vm.expectRevert(abi.encodeWithSelector(DummyTarget.CustomBoom.selector, 42));
        vm.prank(o1);
        ms.executeTransaction(customTx);
    }
}
