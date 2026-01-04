// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

contract CellShop {
    error AccessDenied();
    error TransferFailed();
    error CellTaken(uint256 cell);
    error InsufficientFunds(uint256 actual, uint256 required);

    event CellPurchased(address buyer, uint256 cell);

    /// @notice Receives Ether proceeds from cell purchases
    address public immutable admin;

    /// @notice Price (in Ether) of a single cell
    uint256 public immutable price;

    /// @notice Maps cells to owners
    mapping (uint256 => address) public owner;

    bytes32 private constant CELL_MAGIC_PREFIX = keccak256("mega");

    constructor(address payable _admin, uint256 _price) {
        admin = _admin;
        price = _price;
    }

    /// @notice Buys the specified cell
    function buy(uint256 cell) external payable {
        if (owner[cell] != address(0)) revert CellTaken(cell);
        if (msg.value < price) revert InsufficientFunds(msg.value, price);
        owner[cell] = msg.sender;
        emit CellPurchased(msg.sender, cell);
        (bool ok, ) = payable(admin).call{value: msg.value}("");
        if (!ok) revert TransferFailed();
    }

    function read(uint256 cell) external view returns (bytes32) {
        bytes32 slot = keccak256(abi.encode(CELL_MAGIC_PREFIX, cell));
        bytes32 val;
        assembly { val := sload(slot) }
        return val;
    }

    /// @notice Modifies the value of the specified cell
    function write(uint256 cell, bytes32 value) external {
        if (msg.sender != owner[cell]) revert AccessDenied();
        bytes32 slot = keccak256(abi.encode(CELL_MAGIC_PREFIX, cell));
        assembly { sstore(slot, value) }
    }
}

