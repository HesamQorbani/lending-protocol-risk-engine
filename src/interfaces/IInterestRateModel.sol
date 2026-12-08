// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @notice Calculates the annual borrowing rate from pool utilization.
interface IInterestRateModel {
    /// @notice Returns the annual interest rate using WAD precision.
    /// @param utilizationWad Pool utilization, where 1e18 represents 100%.
    function getBorrowRate(uint256 utilizationWad) external view returns (uint256 rateWad);
}
