// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @notice Minimal surface for order book and integrations.
interface IPredictionMarket {
    function collateral() external view returns (IERC20);

    function YES() external view returns (uint256);

    function NO() external view returns (uint256);

    function resolved() external view returns (bool);

    function winningOutcome() external view returns (uint256);

    function endTime() external view returns (uint256);
}
