// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { console2 } from "forge-std/console2.sol";

import { LendingPoolMockToken, LendingPoolMockOracle } from "../unit/LendingPool.t.sol";

import { LendingPool } from "../../src/LendingPool.sol";
import { RiskEngine } from "../../src/RiskEngine.sol";
import { ProtocolConfig } from "../../src/ProtocolConfig.sol";
import { InterestRateModel } from "../../src/InterestRateModel.sol";
import { LendingMath } from "../../src/libraries/LendingMath.sol";

contract LendingPoolInvariantHandler is Test {
    LendingPool public immutable pool;
    LendingPoolMockToken public immutable debtToken;
    LendingPoolMockToken public immutable collateralToken;

    address[4] public actors;

    uint256 public successfulSupplies;
    uint256 public successfulWithdrawals;
    uint256 public successfulCollateralDeposits;
    uint256 public successfulCollateralWithdrawals;
    uint256 public successfulBorrows;
    uint256 public successfulRepayments;
    uint256 public successfulAccruals;
    uint256 public successfulDonations;

    bytes private lastError;
    uint256 public lastFailedAction;

    constructor(
        LendingPool pool_,
        LendingPoolMockToken debtToken_,
        LendingPoolMockToken collateralToken_
    ) {
        pool = pool_;
        debtToken = debtToken_;
        collateralToken = collateralToken_;

        for (uint256 i; i < actors.length; ++i) {
            address actor = address(uint160(0x100 + i));
            actors[i] = actor;

            debtToken.mint(actor, 1e30);
            collateralToken.mint(actor, 1e30);

            vm.prank(actor);
            debtToken.approve(address(pool), type(uint256).max);

            vm.prank(actor);
            collateralToken.approve(address(pool), type(uint256).max);
        }

        // Initial liquidity for the invariant test environment.
        vm.prank(actors[0]);
        pool.supply(1e24, actors[0]);

        // Give every actor an initial collateral position.
        // This allows borrow actions to be exercised from the beginning.
        for (uint256 i; i < actors.length; ++i) {
            vm.prank(actors[i]);
            pool.depositCollateral(1e24, actors[i]);
        }
    }

    function getLastError() external view returns (bytes memory) {
        return lastError;
    }

    function _recordFailure(uint256 action, bytes memory reason) internal {
        if (lastError.length == 0) {
            lastFailedAction = action;
            lastError = reason;
        }
    }

    function supply(uint256 actorSeed, uint256 amountSeed) external {
        address actor = actors[actorSeed % actors.length];
        uint256 amount = bound(amountSeed, 1, 1e24);

        vm.prank(actor);
        try pool.supply(amount, actor) returns (uint256) {
            ++successfulSupplies;
        } catch (bytes memory reason) {
            _recordFailure(1, reason);
        }
    }

    function withdraw(uint256 actorSeed, uint256 amountSeed) external {
        address actor = actors[actorSeed % actors.length];

        // Accrue interest before calculating the actor's withdrawable assets.
        pool.accrueInterest();

        uint256 maxAssets = pool.convertToAssets(pool.balanceOf(actor));
        uint256 availableCash = pool.accountedCash();

        if (maxAssets > availableCash) {
            maxAssets = availableCash;
        }

        if (maxAssets == 0) {
            return;
        }

        uint256 amount = bound(amountSeed, 1, maxAssets);

        vm.prank(actor);
        try pool.withdraw(amount, actor, actor) returns (uint256) {
            ++successfulWithdrawals;
        } catch (bytes memory reason) {
            _recordFailure(2, reason);
        }
    }

    function depositCollateral(uint256 actorSeed, uint256 amountSeed) external {
        address actor = actors[actorSeed % actors.length];
        uint256 amount = bound(amountSeed, 1, 1e24);

        vm.prank(actor);
        try pool.depositCollateral(amount, actor) {
            ++successfulCollateralDeposits;
        } catch (bytes memory reason) {
            _recordFailure(3, reason);
        }
    }

    function withdrawCollateral(uint256 actorSeed, uint256 amountSeed) external {
        address actor = actors[actorSeed % actors.length];

        try pool.accrueInterest() {
        // Continue with the withdrawal calculation.
        }
        catch (bytes memory reason) {
            _recordFailure(4, reason);
            return;
        }

        uint256 currentCollateral = pool.collateralBalance(actor);

        if (currentCollateral == 0) return;

        uint256 currentDebt =
            LendingMath.debtFromShares(pool.borrowShares(actor), pool.borrowIndex());

        // Find the maximum withdrawal that preserves the LTV requirement.
        uint256 low;
        uint256 high = currentCollateral;

        while (low < high) {
            uint256 mid = low + (high - low + 1) / 2;
            uint256 collateralAfter = currentCollateral - mid;

            if (
                currentDebt == 0
                    || pool.riskEngine().isWithdrawalAllowed(collateralAfter, currentDebt)
            ) {
                low = mid;
            } else {
                high = mid - 1;
            }
        }

        if (low == 0) return;

        uint256 amount = bound(amountSeed, 1, low);

        vm.prank(actor);
        try pool.withdrawCollateral(amount, actor, actor) {
            ++successfulCollateralWithdrawals;
        } catch (bytes memory reason) {
            _recordFailure(4, reason);
        }
    }

    function borrow(uint256 actorSeed, uint256 amountSeed) external {
        // Accrue interest before calculating borrowing capacity.
        try pool.accrueInterest() {
        // Continue with the borrow calculation.
        }
        catch (bytes memory reason) {
            _recordFailure(5, reason);
            return;
        }

        uint256 availableCash = pool.accountedCash();

        if (availableCash == 0) return;

        // Search all actors instead of relying on one random actor.
        address borrower;
        uint256 borrowerCollateral;
        uint256 borrowerShares;
        uint256 maxAdditionalDebt;

        uint256 startIndex = actorSeed % actors.length;
        uint256 currentBorrowIndex = pool.borrowIndex();

        for (uint256 i; i < actors.length; ++i) {
            address candidate = actors[(startIndex + i) % actors.length];

            uint256 collateral = pool.collateralBalance(candidate);

            if (collateral == 0) continue;

            uint256 maxDebt = pool.riskEngine().getMaxBorrowAmount(collateral);
            uint256 candidateShares = pool.borrowShares(candidate);

            uint256 currentDebt = LendingMath.debtFromShares(candidateShares, currentBorrowIndex);

            if (maxDebt <= currentDebt) continue;

            uint256 candidateCapacity = maxDebt - currentDebt;

            if (candidateCapacity > availableCash) {
                candidateCapacity = availableCash;
            }

            if (candidateCapacity > maxAdditionalDebt) {
                borrower = candidate;
                borrowerCollateral = collateral;
                borrowerShares = candidateShares;
                maxAdditionalDebt = candidateCapacity;
            }
        }

        if (borrower == address(0) || maxAdditionalDebt == 0) {
            return;
        }

        // Find the largest amount that passes the exact risk check.
        uint256 low;
        uint256 high = maxAdditionalDebt;

        while (low < high) {
            uint256 mid = low + (high - low + 1) / 2;

            uint256 additionalShares = LendingMath.sharesForDebt(mid, currentBorrowIndex);

            uint256 debtAfter =
                LendingMath.debtFromShares(borrowerShares + additionalShares, currentBorrowIndex);

            if (pool.riskEngine().isBorrowAllowed(borrowerCollateral, debtAfter)) {
                low = mid;
            } else {
                high = mid - 1;
            }
        }

        if (low == 0) return;

        uint256 amount = bound(amountSeed, 1, low);

        vm.prank(borrower);
        try pool.borrow(amount, borrower) returns (uint256) {
            ++successfulBorrows;
        } catch (bytes memory reason) {
            _recordFailure(5, reason);
        }
    }

    function repay(uint256 actorSeed, uint256 amountSeed) external {
        // Update the borrow index before calculating the current debt.
        try pool.accrueInterest() {
        // Continue with repayment.
        }
        catch (bytes memory reason) {
            _recordFailure(6, reason);
            return;
        }

        // Search for an actor who actually has outstanding debt.
        address borrower;
        uint256 borrowerShares;

        uint256 startIndex = actorSeed % actors.length;

        for (uint256 i; i < actors.length; ++i) {
            address candidate = actors[(startIndex + i) % actors.length];
            uint256 candidateShares = pool.borrowShares(candidate);

            if (candidateShares != 0) {
                borrower = candidate;
                borrowerShares = candidateShares;
                break;
            }
        }

        if (borrower == address(0)) return;

        uint256 currentBorrowIndex = pool.borrowIndex();

        uint256 currentDebt = LendingMath.debtFromShares(borrowerShares, currentBorrowIndex);

        if (currentDebt == 0) return;

        // Ensure the requested amount can redeem at least one debt share.
        uint256 minimumRepayment = LendingMath.mulDivUp(1, currentBorrowIndex, 1e27);

        if (minimumRepayment > currentDebt) return;

        uint256 repaymentAmount = bound(amountSeed, minimumRepayment, currentDebt);

        vm.prank(borrower);
        try pool.repay(repaymentAmount, borrower) returns (uint256, uint256) {
            ++successfulRepayments;
        } catch (bytes memory reason) {
            _recordFailure(6, reason);
        }
    }

    function accrueInterest(uint256 timeSeed) external {
        uint256 elapsed = bound(timeSeed, 1, 30 days);
        vm.warp(block.timestamp + elapsed);

        try pool.accrueInterest() {
            ++successfulAccruals;
        } catch (bytes memory reason) {
            _recordFailure(7, reason);
        }
    }

    function donate(uint256 amountSeed) external {
        uint256 amount = bound(amountSeed, 1, 1e18);

        debtToken.mint(address(this), amount);
        debtToken.transfer(address(pool), amount);

        ++successfulDonations;
    }
}

contract LendingPoolInvariantTest is Test {
    LendingPoolMockToken internal debtToken;
    LendingPoolMockToken internal collateralToken;
    LendingPoolMockOracle internal oracle;

    ProtocolConfig internal config;
    InterestRateModel internal rateModel;
    RiskEngine internal riskEngine;
    LendingPool internal pool;

    LendingPoolInvariantHandler internal handler;

    uint256 internal constant RAY = 1e27;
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

        handler = new LendingPoolInvariantHandler(pool, debtToken, collateralToken);

        targetContract(address(handler));
    }

    function afterInvariant() public view {
        console2.log("===== HANDLER FAILURE SUMMARY =====");
        console2.log("Action code (0 = no failure):");
        console2.logUint(handler.lastFailedAction());
        console2.log("Revert data:");
        console2.logBytes(handler.getLastError());

        console2.log("===== SUCCESS COUNTERS =====");

        console2.log("Supply:");
        console2.logUint(handler.successfulSupplies());

        console2.log("Withdraw:");
        console2.logUint(handler.successfulWithdrawals());

        console2.log("Collateral deposit:");
        console2.logUint(handler.successfulCollateralDeposits());

        console2.log("Collateral withdrawal:");
        console2.logUint(handler.successfulCollateralWithdrawals());

        console2.log("Borrow:");
        console2.logUint(handler.successfulBorrows());

        console2.log("Repay:");
        console2.logUint(handler.successfulRepayments());

        console2.log("Accrual:");
        console2.logUint(handler.successfulAccruals());

        console2.log("Donation:");
        console2.logUint(handler.successfulDonations());

        assertEq(
            handler.lastFailedAction(), 0, "Unexpected handler failure during invariant testing"
        );
    }

    function invariant_TotalBorrowSharesEqualTrackedBorrowerShares() public view {
        uint256 sum;

        for (uint256 i; i < 4; ++i) {
            sum += pool.borrowShares(handler.actors(i));
        }

        assertEq(pool.totalBorrowShares(), sum);
    }

    function invariant_TotalSupplyEqualsTrackedLenderShares() public view {
        uint256 sum;

        for (uint256 i; i < 4; ++i) {
            sum += pool.balanceOf(handler.actors(i));
        }

        assertEq(pool.totalSupply(), sum);
    }

    function invariant_DebtTokenBalanceCoversAccountedCash() public view {
        assertGe(debtToken.balanceOf(address(pool)), pool.accountedCash());
    }

    function invariant_CollateralBalanceCoversRecordedCollateral() public view {
        uint256 recordedCollateral;

        for (uint256 i; i < 4; ++i) {
            recordedCollateral += pool.collateralBalance(handler.actors(i));
        }

        assertGe(collateralToken.balanceOf(address(pool)), recordedCollateral);
    }

    function invariant_BorrowIndexNeverFallsBelowRAY() public view {
        assertGe(pool.borrowIndex(), RAY);
    }

    function invariant_AccrualTimestampIsNotInTheFuture() public view {
        assertLe(pool.lastAccrualTimestamp(), block.timestamp);
    }

    function invariant_BorrowRateDoesNotExceedMaximum() public view {
        assertLe(pool.currentBorrowRate(), MAX_BORROW_RATE);
    }

    function invariant_AggregateDebtRoundingGapIsBoundedByActiveBorrowers() public view {
        uint256 individualDebtSum;
        uint256 activeBorrowers;

        uint256 currentBorrowIndex = pool.borrowIndex();

        for (uint256 i; i < 4; ++i) {
            uint256 shares = pool.borrowShares(handler.actors(i));

            if (shares == 0) {
                continue;
            }

            ++activeBorrowers;

            individualDebtSum += LendingMath.debtFromShares(shares, currentBorrowIndex);
        }

        uint256 aggregateDebt = pool.totalDebt();

        assertGe(individualDebtSum, aggregateDebt);

        uint256 roundingGap = individualDebtSum - aggregateDebt;

        if (activeBorrowers == 0) {
            assertEq(roundingGap, 0);
        } else {
            assertLe(roundingGap, activeBorrowers - 1);
        }
    }
}
