// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { Ownable2Step } from "@openzeppelin/contracts/access/Ownable2Step.sol";

import { IProtocolConfig } from "./interfaces/IProtocolConfig.sol";

/// @title ProtocolConfig
/// @notice Central source of truth for protocol risk parameters.
/// @dev Risk parameter changes are restricted to the two-step owner.
contract ProtocolConfig is Ownable2Step, IProtocolConfig {
    uint256 public constant WAD = 1e18;

    uint256 public constant MAX_LIQUIDATION_BONUS = 0.1e18;

    uint256 public constant DEFAULT_MAX_LTV = 0.75e18;
    uint256 public constant DEFAULT_LIQUIDATION_THRESHOLD = 0.8e18;
    uint256 public constant DEFAULT_CLOSE_FACTOR = 0.5e18;
    uint256 public constant DEFAULT_LIQUIDATION_BONUS = 0.05e18;

    uint256 public override maxLtv;
    uint256 public override liquidationThreshold;
    uint256 public override closeFactor;
    uint256 public override liquidationBonus;

    error InvalidRiskParameters();
    error LiquidationBonusTooHigh();

    event RiskParametersUpdated(
        uint256 maxLtv, uint256 liquidationThreshold, uint256 closeFactor, uint256 liquidationBonus
    );

    constructor(address initialOwner) Ownable(initialOwner) {
        _setRiskParameters(
            DEFAULT_MAX_LTV,
            DEFAULT_LIQUIDATION_THRESHOLD,
            DEFAULT_CLOSE_FACTOR,
            DEFAULT_LIQUIDATION_BONUS
        );
    }

    /// @notice Atomically updates all risk parameters.
    /// @dev Partial updates are intentionally not supported.
    function setRiskParameters(
        uint256 newMaxLtv,
        uint256 newLiquidationThreshold,
        uint256 newCloseFactor,
        uint256 newLiquidationBonus
    ) external onlyOwner {
        _setRiskParameters(newMaxLtv, newLiquidationThreshold, newCloseFactor, newLiquidationBonus);
    }

    function _setRiskParameters(
        uint256 newMaxLtv,
        uint256 newLiquidationThreshold,
        uint256 newCloseFactor,
        uint256 newLiquidationBonus
    ) internal {
        if (
            newMaxLtv == 0 || newMaxLtv >= newLiquidationThreshold || newLiquidationThreshold > WAD
                || newCloseFactor == 0 || newCloseFactor > WAD
        ) {
            revert InvalidRiskParameters();
        }

        if (newLiquidationBonus > MAX_LIQUIDATION_BONUS) {
            revert LiquidationBonusTooHigh();
        }

        maxLtv = newMaxLtv;
        liquidationThreshold = newLiquidationThreshold;
        closeFactor = newCloseFactor;
        liquidationBonus = newLiquidationBonus;

        emit RiskParametersUpdated(
            newMaxLtv, newLiquidationThreshold, newCloseFactor, newLiquidationBonus
        );
    }
}
