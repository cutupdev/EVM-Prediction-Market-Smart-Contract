# EVM prediction market (Polymarket-style fork)

Solidity smart contracts for a **binary** prediction market: collateral splits into a **YES / NO** token pair (full-set mechanics similar in spirit to Gnosis Conditional Tokens / Polymarket’s CTF), optional **on-chain limit order book** for the YES leg, and **oracle resolution** with **winner redeem**.

> **Scope note:** You asked for “Solana” and “Solidity” in the same brief. **Solidity targets EVM chains** (Ethereum, L2s, etc.). **Native Solana programs are written in Rust** (typically with Anchor). This repository matches the **EVM + Solidity** stack and the repo name `EVM-Prediction-Market-Smart-Contract`.

## What is implemented

| Area | Behavior |
|------|----------|
| **Bet / mint** | `split(amount)` locks collateral and mints `amount` of YES (`id = 1`) and NO (`id = 2`). |
| **Merge** | `merge(amount)` burns equal YES+NO and returns collateral (only before resolution). |
| **Trading** | `OrderBook` supports limit **bids** (buy YES with collateral) and **asks** (sell YES). Crossing orders match at the **ask price**; better bids get a **collateral rebate**. |
| **Resolution** | After `endTime`, the **oracle** calls `resolve(YES \| NO)`. |
| **Settlement** | Holders of the winning outcome call `redeem(amount)` to burn winners 1:1 for collateral. |

## Contracts

- `contracts/MockERC20.sol` — 18-decimal mintable collateral for tests/devnets.
- `contracts/PredictionMarket.sol` — ERC-1155 YES/NO, split/merge/resolve/redeem.
- `contracts/OrderBook.sol` — YES limit order book (escrows collateral on bids, YES on asks).
- `contracts/MarketFactory.sol` — deploys a market + its order book; market `owner` is the factory caller.

## Quick start

```bash
npm install
npx hardhat compile
npx hardhat test
```

Copy `.env.example` to `.env` and fill values if you use `hardhat.config.ts` networks (e.g. Sepolia).

## Order book pricing

- Price is **collateral per 1e18 YES tokens** (1.0e18 = “1 YES token” in internal units).
- Valid range: `(0, 1e18]` — interpret as implied probability scale for demos; no enforced sum with NO (this is not a complete CLOB on both legs).

## Polymarket differences (intentional simplifications)

- Polymarket uses **off-chain** CLOB + on-chain **CTF** settlement; this repo adds a **small on-chain** book for learning and integration tests (gas and liquidity differ greatly from production).
- No **neg-risk** / multi-outcome router, no **UMA** flow, no **fee** module, no **proxy** factory — easy to extend behind this baseline.

## Scripts layout

- `test/prediction-market.test.ts` — split/merge, resolve, redeem.
- `test/orderbook.test.ts` — match, rebate, cancel, trading window.

## Contact Information
- Telegram: https://t.me/DevCutup
- Twitter: https://x.com/devcutup
