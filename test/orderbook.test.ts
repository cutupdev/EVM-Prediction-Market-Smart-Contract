import { expect } from "chai";
import { ethers } from "hardhat";
import { time } from "@nomicfoundation/hardhat-network-helpers";
import type { MockERC20, MarketFactory, PredictionMarket, OrderBook } from "../typechain-types";

describe("OrderBook (YES limit orders)", function () {
  const uri = "https://example.com/meta/{id}.json";
  const WAD = ethers.parseEther("1");

  async function deployFixture() {
    const [owner, oracle, alice, bob] = await ethers.getSigners();

    const Mock = await ethers.getContractFactory("MockERC20");
    const collateral = (await Mock.deploy("Mock USDC", "mUSDC", 18)) as MockERC20;
    await collateral.waitForDeployment();

    const endTime = (await time.latest()) + 7 * 24 * 3600;

    const Factory = await ethers.getContractFactory("MarketFactory");
    const factory = (await Factory.deploy()) as MarketFactory;
    await factory.waitForDeployment();

    const tx = await factory.createMarket(await collateral.getAddress(), oracle.address, endTime, uri);
    const receipt = await tx.wait();
    const log = receipt!.logs.find((l) => {
      try {
        return factory.interface.parseLog(l as { topics: string[]; data: string })?.name === "MarketCreated";
      } catch {
        return false;
      }
    });
    const parsed = factory.interface.parseLog(log as { topics: string[]; data: string });
    const marketAddr = parsed!.args.market as string;
    const orderBookAddr = parsed!.args.orderBook as string;

    const market = (await ethers.getContractAt("PredictionMarket", marketAddr)) as PredictionMarket;
    const orderBook = (await ethers.getContractAt("OrderBook", orderBookAddr)) as OrderBook;

    for (const u of [alice, bob]) {
      await collateral.mint(u.address, ethers.parseEther("10000"));
    }

    return { owner, oracle, alice, bob, collateral, market, orderBook, endTime };
  }

  it("matches bid and ask at ask price; buyer receives YES", async function () {
    const { alice, bob, collateral, market, orderBook } = await deployFixture();
    const size = ethers.parseEther("30");
    const bidPrice = ethers.parseEther("0.6");
    const askPrice = ethers.parseEther("0.5");

    await collateral.connect(alice).approve(await market.getAddress(), size);
    await market.connect(alice).split(size);

    await market.connect(alice).setApprovalForAll(await orderBook.getAddress(), true);
    await collateral.connect(bob).approve(await orderBook.getAddress(), ethers.MaxUint256);

    const askTx = await orderBook.connect(alice).placeAsk(askPrice, size);
    await expect(askTx).to.emit(orderBook, "OrderPlaced");

    const bidTx = await orderBook.connect(bob).placeBid(bidPrice, size);
    await expect(bidTx).to.emit(orderBook, "Trade");

    const execPaid = (size * askPrice) / WAD;
    const aliceAfterSplit = ethers.parseEther("10000") - size;
    expect(await collateral.balanceOf(alice.address)).to.equal(aliceAfterSplit + execPaid);
    expect(await market.balanceOf(bob.address, 1n)).to.equal(size);
    expect(await orderBook.bidCount()).to.equal(0n);
    expect(await orderBook.askCount()).to.equal(0n);
  });

  it("rebates excess bid collateral when execution is tighter than limit", async function () {
    const { alice, bob, collateral, market, orderBook } = await deployFixture();
    const size = ethers.parseEther("10");
    const bidPrice = ethers.parseEther("0.7");
    const askPrice = ethers.parseEther("0.4");

    await collateral.connect(alice).approve(await market.getAddress(), size);
    await market.connect(alice).split(size);
    await market.connect(alice).setApprovalForAll(await orderBook.getAddress(), true);
    await collateral.connect(bob).approve(await orderBook.getAddress(), ethers.MaxUint256);

    await orderBook.connect(alice).placeAsk(askPrice, size);

    const bobBefore = await collateral.balanceOf(bob.address);
    await orderBook.connect(bob).placeBid(bidPrice, size);
    const bobAfter = await collateral.balanceOf(bob.address);

    const locked = (size * bidPrice) / WAD;
    const paidToSeller = (size * askPrice) / WAD;
    const rebate = (size * (bidPrice - askPrice)) / WAD;
    expect(locked).to.equal(paidToSeller + rebate);
    expect(bobBefore - bobAfter).to.equal(paidToSeller);
  });

  it("cancelOrder refunds resting bid collateral", async function () {
    const { bob, collateral, market, orderBook } = await deployFixture();
    const size = ethers.parseEther("20");
    const price = ethers.parseEther("0.55");

    await collateral.connect(bob).approve(await orderBook.getAddress(), ethers.MaxUint256);
    const before = await collateral.balanceOf(bob.address);
    await orderBook.connect(bob).placeBid(price, size);
    const afterPlace = await collateral.balanceOf(bob.address);
    const locked = (size * price) / WAD;
    expect(before - afterPlace).to.equal(locked);

    // Parse OrderPlaced from last receipt — use order id 1 for first order
    await orderBook.connect(bob).cancelOrder(1n);
    expect(await collateral.balanceOf(bob.address)).to.equal(before);
  });

  it("reverts new orders after market endTime", async function () {
    const { alice, bob, collateral, market, orderBook, endTime } = await deployFixture();
    const size = ethers.parseEther("5");

    await collateral.connect(alice).approve(await market.getAddress(), size);
    await market.connect(alice).split(size);
    await market.connect(alice).setApprovalForAll(await orderBook.getAddress(), true);
    await collateral.connect(bob).approve(await orderBook.getAddress(), ethers.MaxUint256);

    await time.increaseTo(BigInt(endTime) + 1n);

    await expect(orderBook.connect(alice).placeAsk(ethers.parseEther("0.5"), size)).to.be.revertedWithCustomError(
      orderBook,
      "TradingClosed"
    );
    await expect(orderBook.connect(bob).placeBid(ethers.parseEther("0.5"), size)).to.be.revertedWithCustomError(
      orderBook,
      "TradingClosed"
    );
  });
});
