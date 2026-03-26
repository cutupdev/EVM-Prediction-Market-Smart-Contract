// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC1155} from "@openzeppelin/contracts/token/ERC1155/IERC1155.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

import {IPredictionMarket} from "./interfaces/IPredictionMarket.sol";

/// @title On-chain limit order book for YES outcome tokens
/// @dev Price is quoted as collateral wei paid per 1e18 YES tokens (WAD). Matches price-time by scanning open orders (demo-scale book).
contract OrderBook is ReentrancyGuard {
    using SafeERC20 for IERC20;

    uint256 internal constant WAD = 1e18;

    IPredictionMarket public immutable market;
    IERC20 public immutable collateral;
    uint256 public immutable yesId;

    uint256 public nextOrderId = 1;

    struct Order {
        address maker;
        uint256 price;
        uint256 remaining;
        bool isBid;
        bool active;
    }

    mapping(uint256 => Order) public orders;
    uint256[] public bidOrderIds;
    uint256[] public askOrderIds;

    event OrderPlaced(uint256 indexed orderId, address indexed maker, uint256 price, uint256 size, bool isBid);
    event OrderCancelled(uint256 indexed orderId);
    event Trade(
        uint256 indexed bidId,
        uint256 indexed askId,
        address buyer,
        address seller,
        uint256 fillSize,
        uint256 execPrice
    );

    error InactiveOrder();
    error NotMaker();
    error InvalidPrice();
    error ZeroSize();
    error MarketResolved();
    error TradingClosed();
    constructor(IPredictionMarket market_) {
        market = market_;
        collateral = market_.collateral();
        yesId = market_.YES();
    }

    modifier marketOpen() {
        if (market.resolved()) revert MarketResolved();
        if (block.timestamp >= market.endTime()) revert TradingClosed();
        _;
    }

    /// @notice Limit buy YES: locks `size * price / WAD` collateral.
    function placeBid(uint256 price, uint256 size) external nonReentrant marketOpen returns (uint256 orderId) {
        if (price == 0 || price > WAD) revert InvalidPrice();
        if (size == 0) revert ZeroSize();

        uint256 cost = (size * price) / WAD;
        collateral.safeTransferFrom(msg.sender, address(this), cost);

        orderId = nextOrderId++;
        orders[orderId] = Order({maker: msg.sender, price: price, remaining: size, isBid: true, active: true});
        bidOrderIds.push(orderId);
        emit OrderPlaced(orderId, msg.sender, price, size, true);

        _matchBid(orderId);
    }

    /// @notice Limit sell YES: escrows YES tokens with this contract.
    function placeAsk(uint256 price, uint256 size) external nonReentrant marketOpen returns (uint256 orderId) {
        if (price == 0 || price > WAD) revert InvalidPrice();
        if (size == 0) revert ZeroSize();

        IERC1155(address(market)).safeTransferFrom(msg.sender, address(this), yesId, size, "");

        orderId = nextOrderId++;
        orders[orderId] = Order({maker: msg.sender, price: price, remaining: size, isBid: false, active: true});
        askOrderIds.push(orderId);
        emit OrderPlaced(orderId, msg.sender, price, size, false);

        _matchAsk(orderId);
    }

    function cancelOrder(uint256 orderId) external nonReentrant {
        Order storage o = orders[orderId];
        if (!o.active) revert InactiveOrder();
        if (o.maker != msg.sender) revert NotMaker();

        o.active = false;
        if (o.isBid) {
            _removeBidById(orderId);
            uint256 refund = (o.remaining * o.price) / WAD;
            if (refund != 0) collateral.safeTransfer(msg.sender, refund);
        } else {
            _removeAskById(orderId);
            if (o.remaining != 0) {
                IERC1155(address(market)).safeTransferFrom(address(this), msg.sender, yesId, o.remaining, "");
            }
        }

        emit OrderCancelled(orderId);
    }

    function _matchBid(uint256 bidId) internal {
        Order storage bid = orders[bidId];
        if (!bid.active || bid.remaining == 0) return;

        for (uint256 i = 0; i < askOrderIds.length && bid.active && bid.remaining != 0; ) {
            uint256 aid = askOrderIds[i];
            Order storage ask = orders[aid];
            if (!ask.active || ask.remaining == 0) {
                unchecked {
                    ++i;
                }
                continue;
            }
            if (ask.price > bid.price) break;

            _fill(bidId, aid);
            if (!bid.active) {
                _removeBidById(bidId);
                break;
            }
            if (!ask.active || ask.remaining == 0) {
                _removeAskAt(i);
            } else {
                unchecked {
                    ++i;
                }
            }
        }
    }

    function _matchAsk(uint256 askId) internal {
        Order storage ask = orders[askId];
        if (!ask.active || ask.remaining == 0) return;

        for (uint256 i = 0; i < bidOrderIds.length && ask.active && ask.remaining != 0; ) {
            uint256 bidId = bidOrderIds[i];
            Order storage bid = orders[bidId];
            if (!bid.active || bid.remaining == 0) {
                unchecked {
                    ++i;
                }
                continue;
            }
            if (bid.price < ask.price) break;

            _fill(bidId, askId);
            if (!ask.active) {
                _removeAskById(askId);
                break;
            }
            if (!bid.active || bid.remaining == 0) {
                _removeBidAt(i);
            } else {
                unchecked {
                    ++i;
                }
            }
        }
    }

    function _fill(uint256 bidId, uint256 askId) internal {
        Order storage bid = orders[bidId];
        Order storage ask = orders[askId];

        uint256 trade = bid.remaining <= ask.remaining ? bid.remaining : ask.remaining;
        uint256 execPrice = ask.price;
        uint256 quotePaid = (trade * execPrice) / WAD;

        bid.remaining -= trade;
        ask.remaining -= trade;

        if (bid.remaining == 0) bid.active = false;
        if (ask.remaining == 0) ask.active = false;

        collateral.safeTransfer(ask.maker, quotePaid);

        if (bid.price > execPrice) {
            uint256 rebate = ((bid.price - execPrice) * trade) / WAD;
            if (rebate != 0) collateral.safeTransfer(bid.maker, rebate);
        }

        IERC1155(address(market)).safeTransferFrom(address(this), bid.maker, yesId, trade, "");

        emit Trade(bidId, askId, bid.maker, ask.maker, trade, execPrice);
    }

    function _removeAskAt(uint256 index) internal {
        uint256 last = askOrderIds.length - 1;
        askOrderIds[index] = askOrderIds[last];
        askOrderIds.pop();
    }

    function _removeBidAt(uint256 index) internal {
        uint256 last = bidOrderIds.length - 1;
        bidOrderIds[index] = bidOrderIds[last];
        bidOrderIds.pop();
    }

    function _removeBidById(uint256 id) internal {
        for (uint256 i = 0; i < bidOrderIds.length; i++) {
            if (bidOrderIds[i] == id) {
                _removeBidAt(i);
                return;
            }
        }
    }

    function _removeAskById(uint256 id) internal {
        for (uint256 i = 0; i < askOrderIds.length; i++) {
            if (askOrderIds[i] == id) {
                _removeAskAt(i);
                return;
            }
        }
    }

    function bidCount() external view returns (uint256) {
        return bidOrderIds.length;
    }

    function askCount() external view returns (uint256) {
        return askOrderIds.length;
    }

    function onERC1155Received(address, address, uint256, uint256, bytes calldata) external pure returns (bytes4) {
        return this.onERC1155Received.selector;
    }

    function onERC1155BatchReceived(address, address, uint256[] calldata, uint256[] calldata, bytes calldata)
        external
        pure
        returns (bytes4)
    {
        return this.onERC1155BatchReceived.selector;
    }
}
