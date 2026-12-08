// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { InterestRateModel } from "../../src/InterestRateModel.sol";

contract InterestRateModelTest is Test {
    uint256 internal constant WAD = 1e18;

    InterestRateModel internal model;

    function setUp() public {
        model = new InterestRateModel(
            80e16, // 80% optimal utilization
            2e16, // 2% base rate
            10e16, // 10% slope below kink
            1e18 // 100% slope above kink
        );
    }

    function test_ZeroUtilizationReturnsBaseRate() public view {
        assertEq(model.getBorrowRate(0), 2e16);
    }

    function test_RateAtHalfUtilization() public view {
        assertEq(model.getBorrowRate(50e16), 825e14);
    }

    function test_RateAtOptimalUtilization() public view {
        assertEq(model.getBorrowRate(80e16), 12e16);
    }

    function test_RateAboveOptimalUtilization() public view {
        assertEq(model.getBorrowRate(90e16), 62e16);
    }

    function test_RateAtFullUtilization() public view {
        assertEq(model.getBorrowRate(WAD), 112e16);
    }

    function testFuzz_RateNeverExceedsConfiguredMaximum(uint256 utilization) public view {
        utilization = bound(utilization, 0, WAD);

        assertLe(model.getBorrowRate(utilization), 112e16);
    }

    function test_RevertWhen_UtilizationExceedsOne() public {
        vm.expectRevert(InterestRateModel.UtilizationAboveOne.selector);
        model.getBorrowRate(WAD + 1);
    }

    function test_RevertWhen_OptimalUtilizationIsZero() public {
        vm.expectRevert(InterestRateModel.InvalidOptimalUtilization.selector);
        new InterestRateModel(0, 2e16, 10e16, 1e18);
    }

    function test_RevertWhen_RateParametersExceedMaximum() public {
        vm.expectRevert(InterestRateModel.InvalidRateParameters.selector);
        new InterestRateModel(80e16, 3e18, 2e18, 1e18);
    }
}
