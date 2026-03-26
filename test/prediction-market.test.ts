import { expect } from "chai";
import { ethers } from "hardhat";
import { time } from "@nomicfoundation/hardhat-network-helpers";
import type { MockERC20, MarketFactory, PredictionMarket } from "../typechain-types";

describe("PredictionMarket (YES/NO split, resolve, redeem)", function () {
  const uri = "https://example.com/meta/{id}.json";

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

    const market = (await ethers.getContractAt("PredictionMarket", marketAddr)) as PredictionMarket;

    await collateral.mint(alice.address, ethers.parseEther("10000"));
    await collateral.mint(bob.address, ethers.parseEther("10000"));

    return { owner, oracle, alice, bob, collateral, factory, market, endTime };
  }

  it("split mints 1:1 YES and NO; merge burns and returns collateral", async function () {
    const { alice, collateral, market } = await deployFixture();
    const amount = ethers.parseEther("100");

    await collateral.connect(alice).approve(await market.getAddress(), amount);
    await expect(market.connect(alice).split(amount))
      .to.emit(market, "Split")
      .withArgs(alice.address, amount);

    expect(await market.balanceOf(alice.address, 1n)).to.equal(amount);
    expect(await market.balanceOf(alice.address, 2n)).to.equal(amount);

    await expect(market.connect(alice).merge(amount))
      .to.emit(market, "Merge")
      .withArgs(alice.address, amount);

    expect(await market.balanceOf(alice.address, 1n)).to.equal(0n);
    expect(await market.balanceOf(alice.address, 2n)).to.equal(0n);
    expect(await collateral.balanceOf(alice.address)).to.equal(ethers.parseEther("10000"));
  });

  it("oracle resolves YES; YES holders redeem collateral", async function () {
    const { oracle, alice, collateral, market, endTime } = await deployFixture();
    const amount = ethers.parseEther("50");

    await collateral.connect(alice).approve(await market.getAddress(), amount);
    await market.connect(alice).split(amount);

    await time.increaseTo(BigInt(endTime) + 1n);

    await expect(market.connect(oracle).resolve(1n)).to.emit(market, "MarketResolved").withArgs(1n);

    await expect(market.connect(alice).redeem(amount))
      .to.emit(market, "Redeemed")
      .withArgs(alice.address, amount);

    expect(await collateral.balanceOf(alice.address)).to.equal(ethers.parseEther("10000"));
  });

  it("NO wins: NO redeems to collateral; YES remains on the book", async function () {
    const { oracle, alice, collateral, market, endTime } = await deployFixture();
    const amount = ethers.parseEther("40");

    await collateral.connect(alice).approve(await market.getAddress(), amount);
    await market.connect(alice).split(amount);

    await time.increaseTo(BigInt(endTime) + 1n);
    await market.connect(oracle).resolve(2n);

    await market.connect(alice).redeem(amount);
    expect(await collateral.balanceOf(alice.address)).to.equal(ethers.parseEther("10000"));
    expect(await market.balanceOf(alice.address, 1n)).to.equal(amount);
    expect(await market.balanceOf(alice.address, 2n)).to.equal(0n);
  });

  it("reverts redeem when not resolved", async function () {
    const { alice, collateral, market } = await deployFixture();
    const amount = ethers.parseEther("10");
    await collateral.connect(alice).approve(await market.getAddress(), amount);
    await market.connect(alice).split(amount);

    await expect(market.connect(alice).redeem(amount)).to.be.revertedWithCustomError(market, "MarketNotResolved");
  });
});
