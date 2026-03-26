// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC1155} from "@openzeppelin/contracts/token/ERC1155/ERC1155.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @title Binary prediction market (Polymarket-style CTF-lite)
/// @dev One collateral unit splits into 1 YES + 1 NO (full set). After resolution, winning token redeems 1:1 for collateral.
contract PredictionMarket is ERC1155, Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    uint256 public constant YES = 1;
    uint256 public constant NO = 2;

    IERC20 public immutable collateral;
    address public oracle;
    uint256 public immutable endTime;

    bool public resolved;
    uint256 public winningOutcome;

    event OracleUpdated(address indexed previousOracle, address indexed nextOracle);
    event Split(address indexed account, uint256 amount);
    event Merge(address indexed account, uint256 amount);
    event MarketResolved(uint256 winningOutcome);
    event Redeemed(address indexed account, uint256 amount);

    error MarketResolved_();
    error MarketNotResolved();
    error NotOracle();
    error TradingClosed();
    error InvalidOutcome();
    error ZeroAmount();

    constructor(
        IERC20 collateral_,
        address oracle_,
        uint256 endTime_,
        string memory uri_,
        address initialOwner
    ) ERC1155(uri_) Ownable(initialOwner) {
        collateral = collateral_;
        oracle = oracle_;
        endTime = endTime_;
    }

    function setOracle(address nextOracle) external onlyOwner {
        if (resolved) revert MarketResolved_();
        address prev = oracle;
        oracle = nextOracle;
        emit OracleUpdated(prev, nextOracle);
    }

    /// @notice Deposit collateral to mint equal YES and NO (full sets).
    function split(uint256 amount) external nonReentrant {
        if (resolved) revert MarketResolved_();
        if (block.timestamp >= endTime) revert TradingClosed();
        if (amount == 0) revert ZeroAmount();

        collateral.safeTransferFrom(msg.sender, address(this), amount);
        _mint(msg.sender, YES, amount, "");
        _mint(msg.sender, NO, amount, "");
        emit Split(msg.sender, amount);
    }

    /// @notice Burn equal YES and NO to recover collateral (only while unresolved).
    function merge(uint256 amount) external nonReentrant {
        if (resolved) revert MarketResolved_();
        if (amount == 0) revert ZeroAmount();

        _burn(msg.sender, YES, amount);
        _burn(msg.sender, NO, amount);
        collateral.safeTransfer(msg.sender, amount);
        emit Merge(msg.sender, amount);
    }

    /// @notice Oracle resolves to YES or NO after trading end.
    function resolve(uint256 outcome) external nonReentrant {
        if (msg.sender != oracle) revert NotOracle();
        if (resolved) revert MarketResolved_();
        if (block.timestamp < endTime) revert TradingClosed();
        if (outcome != YES && outcome != NO) revert InvalidOutcome();

        resolved = true;
        winningOutcome = outcome;
        emit MarketResolved(outcome);
    }

    /// @notice Burn winning outcome tokens for collateral after resolution.
    function redeem(uint256 amount) external nonReentrant {
        if (!resolved) revert MarketNotResolved();
        if (amount == 0) revert ZeroAmount();

        _burn(msg.sender, winningOutcome, amount);
        collateral.safeTransfer(msg.sender, amount);
        emit Redeemed(msg.sender, amount);
    }
}
