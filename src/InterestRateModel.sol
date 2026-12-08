// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { IInterestRateModel } from "./interfaces/IInterestRateModel.sol";
import { LendingMath } from "./libraries/LendingMath.sol";

/// @notice Kink-based annual borrowing interest rate model.
contract InterestRateModel is IInterestRateModel {
    uint256 public constant MAX_RATE = 5e18;

    uint256 public immutable optimalUtilization;
    uint256 public immutable baseRate;
    uint256 public immutable slope1;
    uint256 public immutable slope2;

    error InvalidOptimalUtilization();
    error InvalidRateParameters();
    error UtilizationAboveOne();

    event InterestRateModelConfigured(
        uint256 optimalUtilization, uint256 baseRate, uint256 slope1, uint256 slope2
    );

    constructor(uint256 optimalUtilization_, uint256 baseRate_, uint256 slope1_, uint256 slope2_) {
        if (optimalUtilization_ == 0 || optimalUtilization_ >= 1e18) {
            revert InvalidOptimalUtilization();
        }

        if (
            baseRate_ > MAX_RATE || slope1_ > MAX_RATE || slope2_ > MAX_RATE
                || baseRate_ + slope1_ > MAX_RATE || baseRate_ + slope1_ + slope2_ > MAX_RATE
        ) {
            revert InvalidRateParameters();
        }

        optimalUtilization = optimalUtilization_;
        baseRate = baseRate_;
        slope1 = slope1_;
        slope2 = slope2_;

        emit InterestRateModelConfigured(optimalUtilization_, baseRate_, slope1_, slope2_);
    }

    /// @inheritdoc IInterestRateModel
    function getBorrowRate(uint256 utilizationWad) external view returns (uint256 rateWad) {
        if (utilizationWad > 1e18) revert UtilizationAboveOne();

        if (utilizationWad <= optimalUtilization) {
            uint256 variableRate =
                LendingMath.mulDivDown(slope1, utilizationWad, optimalUtilization);

            return baseRate + variableRate;
        }

        uint256 excessUtilization = utilizationWad - optimalUtilization;
        uint256 remainingUtilization = 1e18 - optimalUtilization;

        uint256 excessRate = LendingMath.mulDivDown(slope2, excessUtilization, remainingUtilization);

        return baseRate + slope1 + excessRate;
    }
}
