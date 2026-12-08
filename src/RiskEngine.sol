// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { IERC20Metadata } from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";

import { IPriceOracle } from "./interfaces/IPriceOracle.sol";
import { IProtocolConfig } from "./interfaces/IProtocolConfig.sol";
import { LendingMath } from "./libraries/LendingMath.sol";

/// @notice Calculates collateral risk and borrowing capacity for one collateral/debt pair.
contract RiskEngine {
    uint256 public constant WAD = 1e18;

    IPriceOracle public immutable priceOracle;
    IProtocolConfig public immutable protocolConfig;

    address public immutable collateralAsset;
    address public immutable debtAsset;

    uint8 public immutable collateralDecimals;
    uint8 public immutable debtDecimals;

    error InvalidAddress();
    error InvalidAssetPair();
    error InvalidTokenDecimals();
    error InvalidRiskParameters();
    error InvalidOracleTimestamp();
    error InvalidOraclePrice();

    constructor(
        address priceOracle_,
        address collateralAsset_,
        address debtAsset_,
        address protocolConfig_
    ) {
        if (
            priceOracle_ == address(0) || collateralAsset_ == address(0) || debtAsset_ == address(0)
                || protocolConfig_ == address(0)
        ) {
            revert InvalidAddress();
        }

        if (
            priceOracle_.code.length == 0 || collateralAsset_.code.length == 0
                || debtAsset_.code.length == 0 || protocolConfig_.code.length == 0
        ) {
            revert InvalidAddress();
        }

        if (collateralAsset_ == debtAsset_) revert InvalidAssetPair();

        priceOracle = IPriceOracle(priceOracle_);
        protocolConfig = IProtocolConfig(protocolConfig_);

        collateralAsset = collateralAsset_;
        debtAsset = debtAsset_;

        collateralDecimals = _readTokenDecimals(collateralAsset_);
        debtDecimals = _readTokenDecimals(debtAsset_);

        _getRiskParameters();
    }

    /// @notice Reads and validates ERC20 decimals.
    function _readTokenDecimals(address asset) internal view returns (uint8 decimals_) {
        try IERC20Metadata(asset).decimals() returns (uint8 tokenDecimals) {
            if (tokenDecimals > 18) revert InvalidTokenDecimals();
            return tokenDecimals;
        } catch {
            revert InvalidTokenDecimals();
        }
    }

    /// @notice Reads and validates the current risk parameters.
    function _getRiskParameters()
        internal
        view
        returns (uint256 currentMaxLtv, uint256 currentLiquidationThreshold)
    {
        currentMaxLtv = protocolConfig.maxLtv();
        currentLiquidationThreshold = protocolConfig.liquidationThreshold();

        if (
            currentMaxLtv == 0 || currentMaxLtv >= currentLiquidationThreshold
                || currentLiquidationThreshold > WAD
        ) {
            revert InvalidRiskParameters();
        }
    }

    /// @notice Returns the current maximum loan-to-value ratio.
    function maxLtv() external view returns (uint256 currentMaxLtv) {
        (currentMaxLtv,) = _getRiskParameters();
    }

    /// @notice Returns the current liquidation threshold.
    function liquidationThreshold() external view returns (uint256 currentLiquidationThreshold) {
        (, currentLiquidationThreshold) = _getRiskParameters();
    }

    /// @dev Reads and validates an oracle response.
    /// @dev Freshness validation is delegated to the configured oracle implementation.
    function _getValidatedPrice(address asset) internal view returns (uint256 price) {
        uint256 updatedAt;
        (price, updatedAt) = priceOracle.getPrice(asset);

        if (price == 0) revert InvalidOraclePrice();

        if (updatedAt == 0 || updatedAt > block.timestamp) {
            revert InvalidOracleTimestamp();
        }
    }

    /// @notice Returns the collateral value in USD with 18 decimals.
    function getCollateralValue(uint256 collateralAmount) public view returns (uint256) {
        uint256 price = _getValidatedPrice(collateralAsset);

        return LendingMath.mulDivDown(collateralAmount, price, 10 ** uint256(collateralDecimals));
    }

    /// @notice Returns the debt value in USD with 18 decimals.
    function getDebtValue(uint256 debtAmount) public view returns (uint256) {
        uint256 price = _getValidatedPrice(debtAsset);

        return LendingMath.mulDivUp(debtAmount, price, 10 ** uint256(debtDecimals));
    }

    /// @notice Returns the maximum debt value allowed by the current LTV.
    function getMaxBorrowValue(uint256 collateralAmount) public view returns (uint256) {
        (uint256 currentMaxLtv,) = _getRiskParameters();

        return LendingMath.mulDivDown(getCollateralValue(collateralAmount), currentMaxLtv, WAD);
    }

    /// @notice Returns the maximum borrow amount in the debt token's smallest units.
    function getMaxBorrowAmount(uint256 collateralAmount) external view returns (uint256) {
        uint256 maxBorrowValue = getMaxBorrowValue(collateralAmount);
        uint256 debtPrice = _getValidatedPrice(debtAsset);

        return LendingMath.mulDivDown(maxBorrowValue, 10 ** uint256(debtDecimals), debtPrice);
    }

    /// @notice Returns the health factor with 18 decimals.
    /// @dev A value below 1e18 means the position is liquidatable.
    function getHealthFactor(uint256 collateralAmount, uint256 debtAmount)
        public
        view
        returns (uint256)
    {
        if (debtAmount == 0) return type(uint256).max;

        (, uint256 currentLiquidationThreshold) = _getRiskParameters();

        uint256 collateralValue = getCollateralValue(collateralAmount);
        uint256 debtValue = getDebtValue(debtAmount);

        return LendingMath.mulDivDown(collateralValue, currentLiquidationThreshold, debtValue);
    }

    /// @notice Checks whether a position remains within the current maximum LTV.
    function isBorrowAllowed(uint256 collateralAmount, uint256 debtAmount)
        external
        view
        returns (bool)
    {
        return getDebtValue(debtAmount) <= getMaxBorrowValue(collateralAmount);
    }

    /// @notice Checks whether a collateral withdrawal preserves the current maximum LTV.
    function isWithdrawalAllowed(uint256 collateralAfterWithdrawal, uint256 debtAmount)
        external
        view
        returns (bool)
    {
        return getDebtValue(debtAmount) <= getMaxBorrowValue(collateralAfterWithdrawal);
    }

    /// @notice Checks whether a position is below the current liquidation threshold.
    function isLiquidatable(uint256 collateralAmount, uint256 debtAmount)
        external
        view
        returns (bool)
    {
        if (debtAmount == 0) return false;

        return getHealthFactor(collateralAmount, debtAmount) < WAD;
    }
}
