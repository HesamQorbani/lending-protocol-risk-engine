// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { ERC20 } from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

import { LendingPool } from "../../src/LendingPool.sol";
import { RiskEngine } from "../../src/RiskEngine.sol";
import { ProtocolConfig } from "../../src/ProtocolConfig.sol";
import { InterestRateModel } from "../../src/InterestRateModel.sol";
import { IPriceOracle } from "../../src/interfaces/IPriceOracle.sol";
import { IInterestRateModel } from "../../src/interfaces/IInterestRateModel.sol";

contract LendingPoolMockToken is ERC20 {
    uint8 private immutable _tokenDecimals;

    constructor(string memory name_, string memory symbol_, uint8 decimals_) ERC20(name_, symbol_) {
        _tokenDecimals = decimals_;
    }

    function decimals() public view override returns (uint8) {
        return _tokenDecimals;
    }

    function mint(address account, uint256 amount) external {
        _mint(account, amount);
    }
}

contract LendingPoolMockOracle is IPriceOracle {
    function getPrice(address) external view returns (uint256 price, uint256 updatedAt) {
        return (1e18, block.timestamp);
    }
}

contract LendingPoolMockRateModel is IInterestRateModel {
    uint256 public rate;

    constructor(uint256 initialRate) {
        rate = initialRate;
    }

    function setRate(uint256 newRate) external {
        rate = newRate;
    }

    function getBorrowRate(uint256) external view returns (uint256 rateWad) {
        return rate;
    }
}

contract LendingPoolTest is Test {
    LendingPoolMockToken internal debtToken;
    LendingPoolMockToken internal collateralToken;
    LendingPoolMockOracle internal oracle;

    ProtocolConfig internal config;
    InterestRateModel internal rateModel;
    RiskEngine internal riskEngine;
    LendingPool internal pool;

    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");

    uint256 internal constant INITIAL_SUPPLY = 100e6;
    uint256 internal constant MAX_BORROW_RATE = 5e18;

    function setUp() public {
        debtToken = new LendingPoolMockToken("Debt Token", "DEBT", 6);
        collateralToken = new LendingPoolMockToken("Collateral Token", "COL", 18);
        oracle = new LendingPoolMockOracle();

        config = new ProtocolConfig(address(this));

        rateModel = new InterestRateModel(0.8e18, 0.02e18, 0.1e18, 1e18);

        riskEngine = new RiskEngine(
            address(oracle), address(collateralToken), address(debtToken), address(config)
        );

        pool = new LendingPool(
            address(debtToken),
            address(collateralToken),
            address(riskEngine),
            address(rateModel),
            address(config)
        );

        debtToken.mint(alice, 1_000e6);
        debtToken.mint(bob, 1_000e6);

        collateralToken.mint(alice, 1_000e18);
        collateralToken.mint(bob, 1_000e18);

        vm.prank(alice);
        debtToken.approve(address(pool), type(uint256).max);

        vm.prank(bob);
        debtToken.approve(address(pool), type(uint256).max);

        vm.prank(alice);
        collateralToken.approve(address(pool), type(uint256).max);

        vm.prank(bob);
        collateralToken.approve(address(pool), type(uint256).max);
    }

    // ------------------------------------------------------------
    // Supply tests
    // ------------------------------------------------------------

    function test_InitialSupplyMintsExpectedShares() public {
        vm.prank(alice);
        uint256 shares = pool.supply(INITIAL_SUPPLY, alice);

        assertEq(shares, INITIAL_SUPPLY * 1e6);
        assertEq(pool.balanceOf(alice), shares);
        assertEq(pool.totalSupply(), shares);
        assertEq(pool.accountedCash(), INITIAL_SUPPLY);
        assertEq(pool.totalAssets(), INITIAL_SUPPLY);
    }

    function test_SecondSupplierReceivesProportionalShares() public {
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        uint256 expectedShares = pool.convertToShares(50e6);

        vm.prank(bob);
        uint256 actualShares = pool.supply(50e6, bob);

        assertEq(actualShares, expectedShares);
        assertEq(pool.accountedCash(), 150e6);
        assertEq(pool.totalAssets(), 150e6);
    }

    function test_DirectDonationDoesNotIncreaseAccountedCash() public {
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        debtToken.mint(address(this), 25e6);
        debtToken.transfer(address(pool), 25e6);

        assertEq(debtToken.balanceOf(address(pool)), 125e6);
        assertEq(pool.accountedCash(), 100e6);
        assertEq(pool.totalAssets(), 100e6);
    }

    function test_RevertWhen_SupplyAmountIsZero() public {
        vm.expectRevert(LendingPool.ZeroAmount.selector);

        vm.prank(alice);
        pool.supply(0, alice);
    }

    function test_RevertWhen_SupplyReceiverIsZero() public {
        vm.expectRevert(LendingPool.InvalidReceiver.selector);

        vm.prank(alice);
        pool.supply(1e6, address(0));
    }

    // ------------------------------------------------------------
    // Withdrawal tests
    // ------------------------------------------------------------

    function test_WithdrawTransfersAssetsAndBurnsShares() public {
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        uint256 sharesBefore = pool.balanceOf(alice);
        uint256 walletBefore = debtToken.balanceOf(alice);

        vm.prank(alice);
        uint256 sharesBurned = pool.withdraw(40e6, alice, alice);

        assertGt(sharesBurned, 0);
        assertLt(sharesBurned, sharesBefore);
        assertEq(pool.balanceOf(alice), sharesBefore - sharesBurned);
        assertEq(pool.accountedCash(), 60e6);
        assertEq(pool.totalAssets(), 60e6);
        assertEq(debtToken.balanceOf(alice), walletBefore + 40e6);
    }

    function test_WithdrawAllAvailableCash() public {
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        vm.prank(alice);
        pool.withdraw(INITIAL_SUPPLY, alice, alice);

        assertEq(pool.accountedCash(), 0);
        assertEq(pool.totalAssets(), 0);
        assertEq(pool.balanceOf(alice), 0);
        assertEq(pool.totalSupply(), 0);
    }

    function test_RevertWhen_WithdrawAmountIsZero() public {
        vm.expectRevert(LendingPool.ZeroAmount.selector);

        vm.prank(alice);
        pool.withdraw(0, alice, alice);
    }

    function test_RevertWhen_WithdrawExceedsAvailableCash() public {
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        vm.expectRevert(LendingPool.InsufficientLiquidity.selector);

        vm.prank(alice);
        pool.withdraw(INITIAL_SUPPLY + 1, alice, alice);
    }

    function test_RevertWhen_UnauthorizedAccountWithdrawsOwnerShares() public {
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        vm.expectRevert(LendingPool.InvalidReceiver.selector);

        vm.prank(bob);
        pool.withdraw(10e6, bob, alice);
    }

    function test_RevertWhen_ReceiverIsPoolItself() public {
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        vm.expectRevert(LendingPool.InvalidReceiver.selector);

        vm.prank(alice);
        pool.withdraw(10e6, address(pool), alice);
    }

    function test_RevertWhen_OwnerHasInsufficientShares() public {
        vm.prank(alice);
        pool.supply(10e6, alice);

        vm.prank(bob);
        pool.supply(10e6, bob);

        vm.expectRevert(LendingPool.InsufficientShares.selector);

        vm.prank(alice);
        pool.withdraw(15e6, alice, alice);
    }

    // ------------------------------------------------------------
    // Collateral deposit tests
    // ------------------------------------------------------------

    function test_DepositCollateralUpdatesReceiverBalance() public {
        vm.prank(alice);
        pool.depositCollateral(100e18, alice);

        assertEq(pool.collateralBalance(alice), 100e18);
        assertEq(collateralToken.balanceOf(address(pool)), 100e18);
    }

    function test_DepositCollateralForAnotherReceiver() public {
        vm.prank(alice);
        pool.depositCollateral(50e18, bob);

        assertEq(pool.collateralBalance(alice), 0);
        assertEq(pool.collateralBalance(bob), 50e18);
    }

    function test_MultipleCollateralDepositsAccumulate() public {
        vm.startPrank(alice);

        pool.depositCollateral(30e18, alice);
        pool.depositCollateral(20e18, alice);

        vm.stopPrank();

        assertEq(pool.collateralBalance(alice), 50e18);
    }

    function test_RevertWhen_CollateralDepositIsZero() public {
        vm.expectRevert(LendingPool.ZeroAmount.selector);

        vm.prank(alice);
        pool.depositCollateral(0, alice);
    }

    function test_RevertWhen_CollateralDepositReceiverIsZero() public {
        vm.expectRevert(LendingPool.InvalidReceiver.selector);

        vm.prank(alice);
        pool.depositCollateral(10e18, address(0));
    }

    // ------------------------------------------------------------
    // Collateral withdrawal tests
    // ------------------------------------------------------------

    function test_WithdrawCollateralWithoutDebt() public {
        vm.prank(alice);
        pool.depositCollateral(100e18, alice);

        vm.prank(alice);
        pool.withdrawCollateral(40e18, alice, alice);

        assertEq(pool.collateralBalance(alice), 60e18);
        assertEq(collateralToken.balanceOf(alice), 940e18);
    }

    function test_WithdrawAllCollateralWithoutDebt() public {
        vm.prank(alice);
        pool.depositCollateral(100e18, alice);

        vm.prank(alice);
        pool.withdrawCollateral(100e18, alice, alice);

        assertEq(pool.collateralBalance(alice), 0);
        assertEq(collateralToken.balanceOf(address(pool)), 0);
    }

    function test_WithdrawCollateralWhenRemainingLtvIsValid() public {
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        vm.prank(alice);
        pool.depositCollateral(100e18, alice);

        vm.prank(alice);
        pool.borrow(50e6, alice);

        vm.prank(alice);
        pool.withdrawCollateral(20e18, alice, alice);

        assertEq(pool.collateralBalance(alice), 80e18);
        assertEq(pool.borrowShares(alice), 50e6);
    }

    function test_RevertWhen_CollateralWithdrawalViolatesLtv() public {
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        vm.prank(alice);
        pool.depositCollateral(100e18, alice);

        vm.prank(alice);
        pool.borrow(50e6, alice);

        vm.expectRevert(LendingPool.WithdrawalNotAllowed.selector);

        vm.prank(alice);
        pool.withdrawCollateral(40e18, alice, alice);
    }

    function test_RevertWhen_CollateralWithdrawalExceedsBalance() public {
        vm.prank(alice);
        pool.depositCollateral(10e18, alice);

        vm.expectRevert(LendingPool.InsufficientCollateral.selector);

        vm.prank(alice);
        pool.withdrawCollateral(11e18, alice, alice);
    }

    function test_RevertWhen_UnauthorizedAccountWithdrawsCollateral() public {
        vm.prank(alice);
        pool.depositCollateral(100e18, alice);

        vm.expectRevert(LendingPool.InvalidReceiver.selector);

        vm.prank(bob);
        pool.withdrawCollateral(10e18, bob, alice);
    }

    function test_RevertWhen_CollateralWithdrawalReceiverIsPool() public {
        vm.prank(alice);
        pool.depositCollateral(100e18, alice);

        vm.expectRevert(LendingPool.InvalidReceiver.selector);

        vm.prank(alice);
        pool.withdrawCollateral(10e18, address(pool), alice);
    }

    // ------------------------------------------------------------
    // Borrow tests
    // ------------------------------------------------------------

    function test_BorrowWithinLtvTransfersDebtTokensAndMintsShares() public {
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        vm.prank(alice);
        pool.depositCollateral(100e18, alice);

        uint256 walletBefore = debtToken.balanceOf(alice);

        vm.prank(alice);
        uint256 shares = pool.borrow(50e6, alice);

        assertEq(shares, 50e6);
        assertEq(pool.borrowShares(alice), 50e6);
        assertEq(pool.totalBorrowShares(), 50e6);
        assertEq(pool.totalDebt(), 50e6);
        assertEq(pool.accountedCash(), 50e6);
        assertEq(debtToken.balanceOf(alice), walletBefore + 50e6);
    }

    function test_BorrowCanSendTokensToAnotherReceiver() public {
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        vm.prank(alice);
        pool.depositCollateral(100e18, alice);

        uint256 bobBalanceBefore = debtToken.balanceOf(bob);

        vm.prank(alice);
        pool.borrow(40e6, bob);

        assertEq(debtToken.balanceOf(bob), bobBalanceBefore + 40e6);
        assertEq(pool.borrowShares(alice), 40e6);
        assertEq(pool.borrowShares(bob), 0);
    }

    function test_RepeatedBorrowsAccumulateBorrowShares() public {
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        vm.prank(alice);
        pool.depositCollateral(100e18, alice);

        vm.startPrank(alice);

        pool.borrow(20e6, alice);
        pool.borrow(30e6, alice);

        vm.stopPrank();

        assertEq(pool.borrowShares(alice), 50e6);
        assertEq(pool.totalBorrowShares(), 50e6);
        assertEq(pool.totalDebt(), 50e6);
        assertEq(pool.accountedCash(), 50e6);
    }

    function test_BorrowAtExactMaximumLtvIsAllowed() public {
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        vm.prank(alice);
        pool.depositCollateral(100e18, alice);

        vm.prank(alice);
        pool.borrow(75e6, alice);

        assertEq(pool.totalDebt(), 75e6);
        assertEq(pool.borrowShares(alice), 75e6);
        assertEq(pool.accountedCash(), 25e6);
    }

    function test_RevertWhen_BorrowAmountIsZero() public {
        vm.expectRevert(LendingPool.ZeroAmount.selector);

        vm.prank(alice);
        pool.borrow(0, alice);
    }

    function test_RevertWhen_BorrowReceiverIsZero() public {
        vm.expectRevert(LendingPool.InvalidReceiver.selector);

        vm.prank(alice);
        pool.borrow(1e6, address(0));
    }

    function test_RevertWhen_BorrowReceiverIsPool() public {
        vm.expectRevert(LendingPool.InvalidReceiver.selector);

        vm.prank(alice);
        pool.borrow(1e6, address(pool));
    }

    function test_RevertWhen_BorrowExceedsAvailableLiquidity() public {
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        vm.prank(alice);
        pool.depositCollateral(1_000e18, alice);

        vm.expectRevert(LendingPool.InsufficientLiquidity.selector);

        vm.prank(alice);
        pool.borrow(INITIAL_SUPPLY + 1, alice);
    }

    function test_RevertWhen_BorrowExceedsMaximumLtv() public {
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        vm.prank(alice);
        pool.depositCollateral(50e18, alice);

        vm.expectRevert(LendingPool.BorrowNotAllowed.selector);

        vm.prank(alice);
        pool.borrow(40e6, alice);
    }

    function test_RevertWhen_BorrowWithoutCollateral() public {
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        vm.expectRevert(LendingPool.BorrowNotAllowed.selector);

        vm.prank(alice);
        pool.borrow(1e6, alice);
    }

    // ------------------------------------------------------------
    // Interest accrual tests
    // ------------------------------------------------------------

    function test_BorrowIndexDoesNotIncreaseWithoutOutstandingDebt() public {
        uint256 initialIndex = pool.borrowIndex();

        uint256 timestamp = vm.getBlockTimestamp();
        vm.warp(timestamp + 30 days);

        pool.accrueInterest();

        assertEq(pool.borrowIndex(), initialIndex);
        assertEq(pool.lastAccrualTimestamp(), block.timestamp);
    }

    function test_BorrowIndexAccruesUsingStoredBorrowRate() public {
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        vm.prank(alice);
        pool.depositCollateral(100e18, alice);

        vm.prank(alice);
        pool.borrow(50e6, alice);

        uint256 initialIndex = pool.borrowIndex();
        uint256 storedRate = pool.currentBorrowRate();

        uint256 elapsed = 30 days;
        uint256 timestamp = vm.getBlockTimestamp();
        vm.warp(timestamp + elapsed);

        pool.accrueInterest();

        uint256 scaledRate = initialIndex * storedRate / 1e18;
        uint256 expectedIncrease = scaledRate * elapsed / 365 days;

        assertEq(pool.borrowIndex(), initialIndex + expectedIncrease);
        assertEq(pool.lastAccrualTimestamp(), block.timestamp);
    }

    function test_RevertWhen_AccrualTimestampMovesBackwards() public {
        vm.warp(block.timestamp + 100);

        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        vm.prank(alice);
        pool.depositCollateral(100e18, alice);

        vm.prank(alice);
        pool.borrow(50e6, alice);

        uint256 checkpoint = pool.lastAccrualTimestamp();

        vm.warp(checkpoint + 1);
        vm.warp(checkpoint - 1);

        vm.expectRevert(abi.encodeWithSignature("Panic(uint256)", 0x11));

        pool.accrueInterest();
    }

    // ------------------------------------------------------------
    // Repayment tests
    // ------------------------------------------------------------

    function test_PartialRepaymentRoundingCanReduceLenderShareValue() public {
        // Alice supplies the initial liquidity.
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        // Both borrowers deposit sufficient collateral.
        vm.prank(alice);
        pool.depositCollateral(100e18, alice);

        vm.prank(bob);
        pool.depositCollateral(100e18, bob);

        // Alice borrows 3 smallest debt-token units at the initial index.
        vm.prank(alice);
        pool.borrow(3, alice);

        // Accrue interest for nine years to increase the borrow index.
        vm.warp(block.timestamp + 9 * 365 days);
        pool.accrueInterest();

        uint256 currentIndex = pool.borrowIndex();

        assertGt(currentIndex, 1.14e27);
        assertLt(currentIndex, 1.2e27);

        // Bob borrows 4 smallest debt-token units at the increased index.
        vm.prank(bob);
        pool.borrow(4, bob);

        assertEq(pool.borrowShares(alice), 3);
        assertEq(pool.borrowShares(bob), 4);

        uint256 aggregateDebtBefore = pool.totalDebt();
        uint256 totalAssetsBefore = pool.totalAssets();

        uint256 aliceShares = pool.balanceOf(alice);
        uint256 aliceAssetsBefore = pool.convertToAssets(aliceShares);

        assertEq(aggregateDebtBefore, 9);

        // Alice requests repayment of 3 units.
        vm.prank(alice);
        (uint256 sharesBurned, uint256 actualRepaid) = pool.repay(3, alice);

        uint256 aggregateDebtAfter = pool.totalDebt();
        uint256 totalAssetsAfter = pool.totalAssets();

        uint256 aliceAssetsAfter = pool.convertToAssets(aliceShares);

        uint256 aggregateDebtDecrease = aggregateDebtBefore - aggregateDebtAfter;

        emit log_named_uint("Borrow index", currentIndex);
        emit log_named_uint("Shares burned", sharesBurned);
        emit log_named_uint("Actual repayment", actualRepaid);
        emit log_named_uint("Aggregate debt decrease", aggregateDebtDecrease);
        emit log_named_uint("Total assets before", totalAssetsBefore);
        emit log_named_uint("Total assets after", totalAssetsAfter);
        emit log_named_uint("Alice share value before", aliceAssetsBefore);
        emit log_named_uint("Alice share value after", aliceAssetsAfter);

        assertEq(sharesBurned, 2);
        assertEq(actualRepaid, 2);
        assertEq(aggregateDebtDecrease, 3);

        assertEq(totalAssetsAfter, totalAssetsBefore - 1);
        assertEq(aliceAssetsAfter, aliceAssetsBefore - 1);
    }

    function test_FullRepaymentRoundingCanIncreaseLenderShareValue() public {
        // Alice supplies the initial liquidity.
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        // Both borrowers deposit sufficient collateral.
        vm.prank(alice);
        pool.depositCollateral(100e18, alice);

        vm.prank(bob);
        pool.depositCollateral(100e18, bob);

        // Alice borrows one smallest debt-token unit at the initial index.
        vm.prank(alice);
        pool.borrow(1, alice);

        // Accrue interest for nine years.
        vm.warp(block.timestamp + 9 * 365 days);
        pool.accrueInterest();

        uint256 currentIndex = pool.borrowIndex();

        assertGt(currentIndex, 1.15e27);
        assertLt(currentIndex, 1.2e27);

        // Bob borrows one smallest debt-token unit at the increased index.
        vm.prank(bob);
        pool.borrow(1, bob);

        assertEq(pool.borrowShares(alice), 1);
        assertEq(pool.borrowShares(bob), 1);

        uint256 aggregateDebtBefore = pool.totalDebt();
        uint256 totalAssetsBefore = pool.totalAssets();

        uint256 aliceShares = pool.balanceOf(alice);
        uint256 aliceAssetsBefore = pool.convertToAssets(aliceShares);

        assertEq(aggregateDebtBefore, 3);

        // Alice fully repays her debt.
        vm.prank(alice);
        (uint256 sharesBurned, uint256 actualRepaid) = pool.repay(2, alice);

        uint256 aggregateDebtAfter = pool.totalDebt();
        uint256 totalAssetsAfter = pool.totalAssets();

        uint256 aliceAssetsAfter = pool.convertToAssets(aliceShares);

        uint256 aggregateDebtDecrease = aggregateDebtBefore - aggregateDebtAfter;

        emit log_named_uint("Borrow index", currentIndex);
        emit log_named_uint("Shares burned", sharesBurned);
        emit log_named_uint("Actual repayment", actualRepaid);
        emit log_named_uint("Aggregate debt decrease", aggregateDebtDecrease);
        emit log_named_uint("Total assets before", totalAssetsBefore);
        emit log_named_uint("Total assets after", totalAssetsAfter);
        emit log_named_uint("Alice share value before", aliceAssetsBefore);
        emit log_named_uint("Alice share value after", aliceAssetsAfter);

        assertEq(sharesBurned, 1);
        assertEq(actualRepaid, 2);
        assertEq(aggregateDebtDecrease, 1);

        assertEq(totalAssetsAfter, totalAssetsBefore + 1);
        assertGt(aliceAssetsAfter, aliceAssetsBefore);
    }

    function test_FullRepaymentBurnsAllBorrowShares() public {
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        vm.prank(alice);
        pool.depositCollateral(100e18, alice);

        vm.prank(alice);
        pool.borrow(50e6, alice);

        uint256 walletBefore = debtToken.balanceOf(alice);

        vm.prank(alice);
        (uint256 shares, uint256 actualRepaid) = pool.repay(50e6, alice);

        assertEq(shares, 50e6);
        assertEq(actualRepaid, 50e6);

        assertEq(pool.borrowShares(alice), 0);
        assertEq(pool.totalBorrowShares(), 0);
        assertEq(pool.totalDebt(), 0);

        assertEq(pool.accountedCash(), INITIAL_SUPPLY);
        assertEq(pool.totalAssets(), INITIAL_SUPPLY);

        assertEq(debtToken.balanceOf(alice), walletBefore - actualRepaid);
    }

    function test_PartialRepaymentBurnsProportionalShares() public {
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        vm.prank(alice);
        pool.depositCollateral(100e18, alice);

        vm.prank(alice);
        pool.borrow(50e6, alice);

        vm.prank(alice);
        (uint256 shares, uint256 actualRepaid) = pool.repay(20e6, alice);

        assertEq(shares, 20e6);
        assertEq(actualRepaid, 20e6);

        assertEq(pool.borrowShares(alice), 30e6);
        assertEq(pool.totalBorrowShares(), 30e6);
        assertEq(pool.totalDebt(), 30e6);

        assertEq(pool.accountedCash(), 70e6);
    }

    function test_AnotherAccountCanRepayOnBehalfOfBorrower() public {
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        vm.prank(alice);
        pool.depositCollateral(100e18, alice);

        vm.prank(alice);
        pool.borrow(50e6, alice);

        uint256 bobBalanceBefore = debtToken.balanceOf(bob);

        vm.prank(bob);
        (uint256 shares, uint256 actualRepaid) = pool.repay(10e6, alice);

        assertEq(shares, 10e6);
        assertEq(actualRepaid, 10e6);

        assertEq(pool.borrowShares(alice), 40e6);
        assertEq(pool.borrowShares(bob), 0);

        assertEq(debtToken.balanceOf(bob), bobBalanceBefore - actualRepaid);
    }

    function test_FullRepaymentDoesNotCollectMoreThanOutstandingDebt() public {
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        vm.prank(alice);
        pool.depositCollateral(100e18, alice);

        vm.prank(alice);
        pool.borrow(50e6, alice);

        uint256 walletBefore = debtToken.balanceOf(alice);

        vm.prank(alice);
        (uint256 shares, uint256 actualRepaid) = pool.repay(100e6, alice);

        assertEq(shares, 50e6);
        assertEq(actualRepaid, 50e6);
        assertEq(debtToken.balanceOf(alice), walletBefore - 50e6);

        assertEq(pool.borrowShares(alice), 0);
        assertEq(pool.totalDebt(), 0);
    }

    function test_PartialRepaymentDoesNotExceedRequestedLimit() public {
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        vm.prank(alice);
        pool.depositCollateral(100e18, alice);

        vm.prank(alice);
        pool.borrow(50e6, alice);

        uint256 repaymentLimit = 10e6;

        vm.prank(alice);
        (, uint256 actualRepaid) = pool.repay(repaymentLimit, alice);

        assertLe(actualRepaid, repaymentLimit);
        assertGt(actualRepaid, 0);
    }

    function test_RevertWhen_RepaymentAmountIsZero() public {
        vm.expectRevert(LendingPool.ZeroAmount.selector);

        vm.prank(alice);
        pool.repay(0, alice);
    }

    function test_RevertWhen_RepaymentBorrowerIsZero() public {
        vm.expectRevert(LendingPool.InvalidReceiver.selector);

        vm.prank(alice);
        pool.repay(10e6, address(0));
    }

    function test_RevertWhen_RepayingAccountHasNoDebt() public {
        vm.expectRevert(LendingPool.NoDebt.selector);

        vm.prank(alice);
        pool.repay(10e6, alice);
    }

    function test_RevertWhen_PartialRepaymentBurnsZeroShares() public {
        vm.prank(alice);
        pool.supply(INITIAL_SUPPLY, alice);

        vm.prank(alice);
        pool.depositCollateral(100e18, alice);

        vm.prank(alice);
        pool.borrow(50e6, alice);

        uint256 timestamp = vm.getBlockTimestamp();
        vm.warp(timestamp + 1);

        vm.expectRevert(LendingPool.ZeroShares.selector);

        vm.prank(alice);
        pool.repay(1, alice);
    }

    // ------------------------------------------------------------
    // Constructor validation tests
    // ------------------------------------------------------------

    function test_RevertWhen_RiskEngineUsesDifferentConfig() public {
        ProtocolConfig anotherConfig = new ProtocolConfig(address(this));

        vm.expectRevert(LendingPool.ConfigMismatch.selector);

        new LendingPool(
            address(debtToken),
            address(collateralToken),
            address(riskEngine),
            address(rateModel),
            address(anotherConfig)
        );
    }

    function test_RevertWhen_InitialBorrowRateExceedsMaximum() public {
        LendingPoolMockRateModel invalidRateModel =
            new LendingPoolMockRateModel(MAX_BORROW_RATE + 1);

        vm.expectRevert(LendingPool.InvalidBorrowRate.selector);

        new LendingPool(
            address(debtToken),
            address(collateralToken),
            address(riskEngine),
            address(invalidRateModel),
            address(config)
        );
    }

    // ------------------------------------------------------------
    // Borrow rate validation tests
    // ------------------------------------------------------------

    function test_RevertWhen_UpdatedBorrowRateExceedsMaximum() public {
        LendingPoolMockRateModel mockRateModel = new LendingPoolMockRateModel(0);

        LendingPool testPool = new LendingPool(
            address(debtToken),
            address(collateralToken),
            address(riskEngine),
            address(mockRateModel),
            address(config)
        );

        mockRateModel.setRate(MAX_BORROW_RATE + 1);

        vm.expectRevert(LendingPool.InvalidBorrowRate.selector);

        testPool.accrueInterest();
    }
}
