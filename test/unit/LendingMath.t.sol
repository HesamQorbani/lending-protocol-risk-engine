// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { LendingMath } from "../../src/libraries/LendingMath.sol";

contract LendingMathTest is Test {
    uint256 internal constant RAY = 1e27;

    function testFuzz_BorrowDebtIncreasesCoverRequestedAssets(
        uint128 userSharesSeed,
        uint128 otherSharesSeed,
        uint128 requestedSeed,
        uint128 indexSeed
    ) public pure {
        uint256 borrowIndex = RAY + (uint256(indexSeed) % (4 * RAY));
        uint256 userShares = uint256(userSharesSeed);
        uint256 otherShares = uint256(otherSharesSeed);
        uint256 requestedAssets = uint256(requestedSeed);

        if (requestedAssets == 0) return;

        uint256 sharesToMint = LendingMath.sharesForDebt(requestedAssets, borrowIndex);

        uint256 borrowerDebtBefore = LendingMath.debtFromShares(userShares, borrowIndex);
        uint256 borrowerDebtAfter =
            LendingMath.debtFromShares(userShares + sharesToMint, borrowIndex);

        uint256 totalSharesBefore = userShares + otherShares;
        uint256 totalDebtBefore = LendingMath.debtFromShares(totalSharesBefore, borrowIndex);
        uint256 totalDebtAfter =
            LendingMath.debtFromShares(totalSharesBefore + sharesToMint, borrowIndex);

        uint256 borrowerIncrease = borrowerDebtAfter - borrowerDebtBefore;
        uint256 aggregateIncrease = totalDebtAfter - totalDebtBefore;

        assertGe(borrowerIncrease, requestedAssets);
        assertGe(aggregateIncrease, requestedAssets);
        assertLe(_difference(borrowerIncrease, aggregateIncrease), 1);
    }

    function testFuzz_PartialRepaymentNeverExceedsLimit(
        uint128 oldSharesSeed,
        uint128 otherSharesSeed,
        uint128 limitSeed,
        uint128 indexSeed
    ) public pure {
        uint256 borrowIndex = RAY + (uint256(indexSeed) % (4 * RAY));
        uint256 oldShares = 1 + (uint256(oldSharesSeed) % 1e30);
        uint256 otherShares = uint256(otherSharesSeed);

        uint256 debtBefore = LendingMath.debtFromShares(oldShares, borrowIndex);
        uint256 repaymentLimit = uint256(limitSeed) % debtBefore;

        if (repaymentLimit == 0) return;

        uint256 sharesToBurn = LendingMath.mulDivDown(repaymentLimit, RAY, borrowIndex);

        if (sharesToBurn == 0) return;

        assertLe(sharesToBurn, oldShares);

        uint256 debtAfter = LendingMath.debtFromShares(oldShares - sharesToBurn, borrowIndex);

        uint256 actualRepayment = debtBefore - debtAfter;

        assertGt(actualRepayment, 0);
        assertLe(actualRepayment, repaymentLimit);

        uint256 totalSharesBefore = oldShares + otherShares;
        uint256 totalSharesAfter = totalSharesBefore - sharesToBurn;

        uint256 aggregateDebtBefore = LendingMath.debtFromShares(totalSharesBefore, borrowIndex);
        uint256 aggregateDebtAfter = LendingMath.debtFromShares(totalSharesAfter, borrowIndex);

        uint256 aggregateDecrease = aggregateDebtBefore - aggregateDebtAfter;

        assertLe(_difference(actualRepayment, aggregateDecrease), 1);
    }

    function testFuzz_ThreeBorrowersRoundingGapIsBounded(
        uint128 sharesASeed,
        uint128 sharesBSeed,
        uint128 sharesCSeed,
        uint128 indexSeed
    ) public pure {
        uint256 borrowIndex = RAY + (uint256(indexSeed) % (4 * RAY));

        uint256 sharesA = uint256(sharesASeed);
        uint256 sharesB = uint256(sharesBSeed);
        uint256 sharesC = uint256(sharesCSeed);

        uint256 individualDebtSum = LendingMath.debtFromShares(sharesA, borrowIndex)
            + LendingMath.debtFromShares(sharesB, borrowIndex)
            + LendingMath.debtFromShares(sharesC, borrowIndex);

        uint256 aggregateDebt = LendingMath.debtFromShares(sharesA + sharesB + sharesC, borrowIndex);

        assertGe(individualDebtSum, aggregateDebt);
        assertLe(individualDebtSum - aggregateDebt, 2);
    }

    function test_PartialRepaymentBelowOneShareCanBurnZeroShares() public pure {
        uint256 sharesToBurn = LendingMath.mulDivDown(1, RAY, 2 * RAY);

        assertEq(sharesToBurn, 0);
    }

    function test_RepeatedSmallBorrowsAccumulateRoundingDifference() public {
        uint256 borrowIndex = 15e26;
        uint256 totalShares;
        uint256 totalRequested;
        uint256 previousAggregateDebt;

        for (uint256 i; i < 10; ++i) {
            uint256 requestedAssets = 1;

            uint256 sharesToMint = LendingMath.sharesForDebt(requestedAssets, borrowIndex);

            totalShares += sharesToMint;
            totalRequested += requestedAssets;

            uint256 currentAggregateDebt = LendingMath.debtFromShares(totalShares, borrowIndex);

            uint256 debtIncrease = currentAggregateDebt - previousAggregateDebt;

            emit log_named_uint("Borrow number", i + 1);
            emit log_named_uint("Requested assets", requestedAssets);
            emit log_named_uint("Debt increase", debtIncrease);
            emit log_named_uint(
                "Cumulative rounding difference", currentAggregateDebt - totalRequested
            );

            previousAggregateDebt = currentAggregateDebt;
        }

        assertGt(previousAggregateDebt, totalRequested);
    }

    function test_SplitBorrowsComparedToSingleBorrow() public {
        uint256 borrowIndex = 15e26;
        uint256 amountPerBorrow = 1e18;
        uint256 numberOfBorrows = 10;
        uint256 totalRequested = amountPerBorrow * numberOfBorrows;

        uint256 splitShares;

        for (uint256 i; i < numberOfBorrows; ++i) {
            splitShares += LendingMath.sharesForDebt(amountPerBorrow, borrowIndex);
        }

        uint256 splitDebt = LendingMath.debtFromShares(splitShares, borrowIndex);

        uint256 singleShares = LendingMath.sharesForDebt(totalRequested, borrowIndex);
        uint256 singleDebt = LendingMath.debtFromShares(singleShares, borrowIndex);

        uint256 additionalRoundingDebt = splitDebt - singleDebt;

        emit log_named_uint("Total requested", totalRequested);
        emit log_named_uint("Split borrow debt", splitDebt);
        emit log_named_uint("Single borrow debt", singleDebt);
        emit log_named_uint("Additional rounding debt", additionalRoundingDebt);

        assertEq(additionalRoundingDebt, 4);
    }

    function test_MultipleBorrowersFullRepaymentAccountingDifference() public {
        uint256 borrowIndex = 15e26;

        // Both borrowers receive one token.
        uint256 borrowerAShares = LendingMath.sharesForDebt(1e18, borrowIndex);
        uint256 borrowerBShares = LendingMath.sharesForDebt(1e18, borrowIndex);

        uint256 totalBorrowShares = borrowerAShares + borrowerBShares;

        uint256 borrowerADebtBefore = LendingMath.debtFromShares(borrowerAShares, borrowIndex);

        uint256 aggregateDebtBefore = LendingMath.debtFromShares(totalBorrowShares, borrowIndex);

        // Borrower A repays their full individual debt.
        uint256 repayment = borrowerADebtBefore;

        uint256 totalBorrowSharesAfter = totalBorrowShares - borrowerAShares;

        uint256 aggregateDebtAfter = LendingMath.debtFromShares(totalBorrowSharesAfter, borrowIndex);

        uint256 aggregateDebtDecrease = aggregateDebtBefore - aggregateDebtAfter;

        emit log_named_uint("Borrower A repayment", repayment);
        emit log_named_uint("Aggregate debt before", aggregateDebtBefore);
        emit log_named_uint("Aggregate debt after", aggregateDebtAfter);
        emit log_named_uint("Aggregate debt decrease", aggregateDebtDecrease);
        emit log_named_uint("Accounting difference", repayment - aggregateDebtDecrease);

        assertEq(totalBorrowSharesAfter, borrowerBShares);
        assertGt(repayment, aggregateDebtDecrease);
        assertEq(repayment - aggregateDebtDecrease, 1);
    }

    function test_MixedBorrowAndRepaymentSequencePreservesRoundingBound() public {
        uint256 borrowIndex = 15e26;

        uint256[3] memory borrowerShares;
        uint256 totalBorrowShares;

        // Ten borrow operations distributed across three borrowers.
        for (uint256 i; i < 10; ++i) {
            uint256 borrowerIndex = i % 3;
            uint256 requestedAssets = (i + 1) * 1e18;

            uint256 sharesToMint = LendingMath.sharesForDebt(requestedAssets, borrowIndex);

            borrowerShares[borrowerIndex] += sharesToMint;
            totalBorrowShares += sharesToMint;
        }

        // Borrower B makes a partial repayment.
        uint256 repaymentLimit = 2e18;

        uint256 sharesToBurn = LendingMath.mulDivDown(repaymentLimit, RAY, borrowIndex);

        assertGt(sharesToBurn, 0);
        assertLe(sharesToBurn, borrowerShares[1]);

        borrowerShares[1] -= sharesToBurn;
        totalBorrowShares -= sharesToBurn;

        // Compare the sum of individual debts with aggregate debt.
        uint256 individualDebtSum;

        for (uint256 i; i < 3; ++i) {
            individualDebtSum += LendingMath.debtFromShares(borrowerShares[i], borrowIndex);
        }

        uint256 aggregateDebt = LendingMath.debtFromShares(totalBorrowShares, borrowIndex);

        uint256 roundingGap = individualDebtSum - aggregateDebt;

        emit log_named_uint("Individual debt sum", individualDebtSum);
        emit log_named_uint("Aggregate debt", aggregateDebt);
        emit log_named_uint("Rounding gap", roundingGap);

        assertGe(individualDebtSum, aggregateDebt);
        assertLe(roundingGap, 2);
    }

    function test_PartialRepaymentCanExceedAggregateDebtDecrease() public {
        uint256 borrowIndex = 12e26; // 1.2 RAY

        // Two borrowers: A has 3 shares, B has 4 shares.
        uint256 borrowerAShares = 3;
        uint256 borrowerBShares = 4;

        uint256 totalSharesBefore = borrowerAShares + borrowerBShares;

        uint256 borrowerDebtBefore = LendingMath.debtFromShares(borrowerAShares, borrowIndex);

        uint256 aggregateDebtBefore = LendingMath.debtFromShares(totalSharesBefore, borrowIndex);

        // Borrower A burns 2 shares.
        uint256 sharesToBurn = 2;

        uint256 borrowerDebtAfter =
            LendingMath.debtFromShares(borrowerAShares - sharesToBurn, borrowIndex);

        uint256 totalSharesAfter = totalSharesBefore - sharesToBurn;

        uint256 aggregateDebtAfter = LendingMath.debtFromShares(totalSharesAfter, borrowIndex);

        uint256 actualRepayment = borrowerDebtBefore - borrowerDebtAfter;
        uint256 aggregateDebtDecrease = aggregateDebtBefore - aggregateDebtAfter;

        emit log_named_uint("Actual repayment", actualRepayment);
        emit log_named_uint("Aggregate debt decrease", aggregateDebtDecrease);
        emit log_named_uint(
            "Total assets change",
            actualRepayment >= aggregateDebtDecrease
                ? actualRepayment - aggregateDebtDecrease
                : aggregateDebtDecrease - actualRepayment
        );

        assertEq(actualRepayment, 2);
        assertEq(aggregateDebtDecrease, 3);
        assertEq(aggregateDebtDecrease - actualRepayment, 1);
    }

    function _difference(uint256 a, uint256 b) internal pure returns (uint256) {
        return a > b ? a - b : b - a;
    }

    function testFuzz_RoundingGapNeverExceedsActiveBorrowersMinusOne(
        uint256 seed,
        uint128 indexSeed
    ) public pure {
        uint256 borrowIndex =
            LendingMath.RAY + (uint256(indexSeed) % (4 * LendingMath.RAY));

        uint256 totalShares;
        uint256 sumIndividualDebt;
        uint256 activeBorrowerCount;

        for (uint256 i = 0; i < 8; i++) {
            // Use the seed to vary which borrowers are active.
            if (((seed >> (i * 8)) & 1) == 0) {
                continue;
            }

            // Generate a positive share balance for this borrower.
            uint256 shares = uint256(keccak256(abi.encode(seed, i))) % 1e30 + 1;

            totalShares += shares;
            sumIndividualDebt += LendingMath.debtFromShares(shares, borrowIndex);
            activeBorrowerCount++;
        }

        // There is no rounding gap when there are no active borrowers.
        if (activeBorrowerCount == 0) {
            return;
        }

        uint256 aggregateDebt = LendingMath.debtFromShares(totalShares, borrowIndex);
        uint256 roundingGap = sumIndividualDebt - aggregateDebt;

        assertTrue(
            sumIndividualDebt >= aggregateDebt,
            "Individual debt sum must not be below aggregate debt"
        );

        assertTrue(
            roundingGap <= activeBorrowerCount - 1, "Rounding gap exceeds active borrower bound"
        );
    }
}
