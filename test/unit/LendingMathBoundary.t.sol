// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { LendingMath } from "../../src/libraries/LendingMath.sol";

contract LendingMathHarness {
    function mulDivDown(uint256 x, uint256 y, uint256 denominator) external pure returns (uint256) {
        return LendingMath.mulDivDown(x, y, denominator);
    }

    function mulDivUp(uint256 x, uint256 y, uint256 denominator) external pure returns (uint256) {
        return LendingMath.mulDivUp(x, y, denominator);
    }

    function utilization(uint256 totalDebt, uint256 totalAssets) external pure returns (uint256) {
        return LendingMath.utilization(totalDebt, totalAssets);
    }
}

contract LendingMathBoundaryTest is Test {
    LendingMathHarness internal harness;

    function setUp() public {
        harness = new LendingMathHarness();
    }

    function test_RevertWhen_MulDivDownDenominatorIsZero() public {
        vm.expectRevert(LendingMath.DivisionByZero.selector);
        harness.mulDivDown(1, 1, 0);
    }

    function test_RevertWhen_MulDivUpDenominatorIsZero() public {
        vm.expectRevert(LendingMath.DivisionByZero.selector);
        harness.mulDivUp(1, 1, 0);
    }

    function test_RevertWhen_UtilizationExceedsOneHundredPercent() public {
        vm.expectRevert(LendingMath.InvalidUtilization.selector);
        harness.utilization(2, 1);
    }
}
