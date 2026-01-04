// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import "forge-std/Test.sol";
import {CellShop} from "src/CellShop.sol";

interface ICellShop {
    error AccessDenied();
    error TransferFailed();
    error CellTaken(uint256 cell);
    error InsufficientFunds(uint256 actual, uint256 required);

    event CellPurchased(address buyer, uint256 cell);

    function admin() external view returns (address);
    function price() external view returns (uint256);
    function owner(uint256 cell) external view returns (address);

    function buy(uint256 cell) external payable;
    function read(uint256 cell) external view returns (bytes32);
    function write(uint256 cell, bytes32 value) external;
}

contract AcceptingAdmin {
    uint256 public received;
    event Received(address indexed from, uint256 amount);

    receive() external payable {
        received += msg.value;
        emit Received(msg.sender, msg.value);
    }
}

contract RevertingAdmin {
    receive() external payable {
        revert("nope");
    }
}

contract CellShopFuzzTest is Test {
    ICellShop storageC;
    AcceptingAdmin admin;

    address alice = address(0xA11CE);
    address bob   = address(0xB0B);

    uint256 constant PRICE = 1 ether;

    function setUp() public {
        admin = new AcceptingAdmin();
        storageC = ICellShop(address(new CellShop(payable(address(admin)), PRICE)));

        vm.deal(alice, 1_000 ether);
        vm.deal(bob, 1_000 ether);
    }

    function testFuzz_constructor_setsAdminAndPrice(uint256 _price) public {
        // Avoid trivial 0-price unless you want to allow it.
        vm.assume(_price > 0);

        AcceptingAdmin a = new AcceptingAdmin();
        ICellShop s = ICellShop(address(new CellShop(payable(address(a)), _price)));

        assertEq(s.admin(), address(a));
        assertEq(s.price(), _price);
    }

    function testFuzz_buy_setsOwner_and_forwardsETH(uint256 cell) public {
        vm.prank(alice);
        storageC.buy{value: PRICE}(cell);

        assertEq(storageC.owner(cell), alice);
        assertEq(address(admin).balance, PRICE);
        assertEq(admin.received(), PRICE);
    }

    function testFuzz_buy_emitsEvent(uint256 cell) public {
        vm.expectEmit(true, true, false, true);
        emit ICellShop.CellPurchased(alice, cell);

        vm.prank(alice);
        storageC.buy{value: PRICE}(cell);
    }

    function testFuzz_buy_reverts_ifTaken(uint256 cell) public {
        vm.prank(alice);
        storageC.buy{value: PRICE}(cell);

        vm.expectRevert(abi.encodeWithSelector(ICellShop.CellTaken.selector, cell));
        vm.prank(bob);
        storageC.buy{value: PRICE}(cell);
    }

    function testFuzz_buy_reverts_ifInsufficientFunds(uint256 cell, uint256 paid) public {
        vm.assume(paid < PRICE);

        vm.expectRevert(abi.encodeWithSelector(ICellShop.InsufficientFunds.selector, paid, PRICE));
        vm.prank(alice);
        storageC.buy{value: paid}(cell);
    }

    function testFuzz_buy_overpayment_forwarded_entirely_currentBehavior(uint256 cell, uint256 extra) public {
        // Bound extra so msg.value doesn't overflow Alice's balance / become absurd
        extra = bound(extra, 1, 100 ether);
        uint256 paid = PRICE + extra;

        uint256 balBefore = address(admin).balance;

        vm.prank(alice);
        storageC.buy{value: paid}(cell);

        assertEq(storageC.owner(cell), alice);
        assertEq(address(admin).balance, balBefore + paid);
        assertEq(admin.received(), paid);
    }

    function testFuzz_write_and_read_roundtrip(uint256 cell, bytes32 v1, bytes32 v2) public {
        vm.prank(alice);
        storageC.buy{value: PRICE}(cell);

        vm.prank(alice);
        storageC.write(cell, v1);
        assertEq(storageC.read(cell), v1);

        vm.prank(alice);
        storageC.write(cell, v2);
        assertEq(storageC.read(cell), v2);
    }

    function testFuzz_write_reverts_ifNotOwner(uint256 cell, bytes32 v) public {
        vm.prank(alice);
        storageC.buy{value: PRICE}(cell);

        vm.expectRevert(ICellShop.AccessDenied.selector);
        vm.prank(bob);
        storageC.write(cell, v);
    }

    function testFuzz_read_unownedCell_returnsZero(uint256 cell) public view {
        assertEq(storageC.owner(cell), address(0));
        assertEq(storageC.read(cell), bytes32(0));
    }

    function testFuzz_buy_reverts_ifAdminRejectsTransfer(uint256 cell) public {
        RevertingAdmin badAdmin = new RevertingAdmin();
        ICellShop bad = ICellShop(address(new CellShop(payable(address(badAdmin)), PRICE)));

        vm.expectRevert(ICellShop.TransferFailed.selector);
        vm.prank(alice);
        bad.buy{value: PRICE}(cell);

        assertEq(bad.owner(cell), address(0));
        assertEq(address(badAdmin).balance, 0);
    }

    function testFuzz_independentCells_doNotInterfere(uint256 cellA, uint256 cellB, bytes32 vA, bytes32 vB) public {
        vm.assume(cellA != cellB);

        vm.startPrank(alice);
        storageC.buy{value: PRICE}(cellA);
        storageC.buy{value: PRICE}(cellB);
        storageC.write(cellA, vA);
        storageC.write(cellB, vB);
        vm.stopPrank();

        assertEq(storageC.read(cellA), vA);
        assertEq(storageC.read(cellB), vB);
        assertEq(storageC.owner(cellA), alice);
        assertEq(storageC.owner(cellB), alice);
    }

    function testFuzz_ownerMappingNotCorruptedByWrites(uint256 cellBuy, uint256 cellWrite, bytes32 v) public {
        // This property is important: writing to a cell must not affect ownership bookkeeping.
        // Make sure we actually buy one cell, and potentially write to another if owned.
        vm.prank(alice);
        storageC.buy{value: PRICE}(cellBuy);

        // If cellWrite isn't the same as cellBuy, Alice doesn't own it, so write should revert.
        if (cellWrite != cellBuy) {
            vm.expectRevert(ICellShop.AccessDenied.selector);
            vm.prank(alice);
            storageC.write(cellWrite, v);

            // Ownership should remain intact.
            assertEq(storageC.owner(cellBuy), alice);
            return;
        }

        // cellWrite == cellBuy: write succeeds, ownership unchanged.
        vm.prank(alice);
        storageC.write(cellWrite, v);
        assertEq(storageC.owner(cellBuy), alice);
        assertEq(storageC.read(cellBuy), v);
    }
}
