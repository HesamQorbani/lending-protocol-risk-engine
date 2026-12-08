// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Math } from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice Shared fixed-point and rounding helpers for the lending protocol.
library LendingMath {
    uint256 internal constant WAD = 1e18;
    uint256 internal constant RAY = 1e27;
    uint256 internal constant SECONDS_PER_YEAR = 365 days;

    error DivisionByZero();
    error InvalidUtilization();

    /// @notice Multiplies and divides, rounding down.
    function mulDivDown(uint256 x, uint256 y, uint256 denominator) internal pure returns (uint256) {
        if (denominator == 0) revert DivisionByZero();
        return Math.mulDiv(x, y, denominator, Math.Rounding.Floor);
    }

    /// @notice Multiplies and divides, rounding up.
    function mulDivUp(uint256 x, uint256 y, uint256 denominator) internal pure returns (uint256) {
        if (denominator == 0) revert DivisionByZero();
        return Math.mulDiv(x, y, denominator, Math.Rounding.Ceil);
    }

    /// @notice Calculates debt from borrow shares, rounding up.
    function debtFromShares(uint256 shares, uint256 borrowIndex) internal pure returns (uint256) {
        return mulDivUp(shares, borrowIndex, RAY);
    }

    /// @notice Calculates borrow shares for a debt amount, rounding up.
    function sharesForDebt(uint256 assets, uint256 borrowIndex) internal pure returns (uint256) {
        return mulDivUp(assets, RAY, borrowIndex);
    }

    /// @notice Calculates utilization using aggregate debt and total assets.
    function utilization(uint256 totalDebt, uint256 totalAssets) internal pure returns (uint256) {
        if (totalAssets == 0) return 0;
        uint256 result = mulDivDown(totalDebt, WAD, totalAssets);
        if (result > WAD) revert InvalidUtilization();
        return result;
    }
}
