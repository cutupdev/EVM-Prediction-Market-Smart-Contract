// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {PredictionMarket} from "./PredictionMarket.sol";
import {OrderBook} from "./OrderBook.sol";

/// @notice Deploys a binary market + dedicated YES order book (Polymarket-style split, with on-chain CLOB).
contract MarketFactory {
    event MarketCreated(
        address indexed market,
        address indexed orderBook,
        address indexed collateral,
        address oracle,
        uint256 endTime
    );

    function createMarket(
        IERC20 collateral,
        address oracle,
        uint256 endTime,
        string calldata metadataUri
    ) external returns (address market, address orderBook) {
        PredictionMarket m = new PredictionMarket(collateral, oracle, endTime, metadataUri, msg.sender);
        OrderBook ob = new OrderBook(m);
        market = address(m);
        orderBook = address(ob);
        emit MarketCreated(market, orderBook, address(collateral), oracle, endTime);
    }
}
