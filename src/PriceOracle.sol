// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { Ownable2Step } from "@openzeppelin/contracts/access/Ownable2Step.sol";
import { IPriceOracle } from "./interfaces/IPriceOracle.sol";

/// @notice Owner-managed educational oracle with explicit price freshness checks.
contract PriceOracle is IPriceOracle, Ownable2Step {
    uint256 public constant DEFAULT_MAX_PRICE_AGE = 1 hours;
    uint256 public constant MAX_ALLOWED_PRICE_AGE = 1 days;

    struct PriceData {
        uint256 price;
        uint256 updatedAt;
    }

    mapping(address asset => PriceData data) private prices;

    uint256 public maxPriceAge;

    error InvalidAsset();
    error InvalidPrice();
    error InvalidMaxPriceAge();
    error UnsupportedAsset();
    error StalePrice();
    error FuturePriceTimestamp();

    event PriceUpdated(address indexed asset, uint256 price, uint256 updatedAt);
    event MaxPriceAgeUpdated(uint256 previousAge, uint256 newAge);

    constructor(address initialOwner) Ownable(initialOwner) {
        maxPriceAge = DEFAULT_MAX_PRICE_AGE;
    }

    /// @notice Sets a normalized 18-decimal price for an asset.
    function setPrice(address asset, uint256 price) external onlyOwner {
        if (asset == address(0)) revert InvalidAsset();
        if (price == 0) revert InvalidPrice();

        uint256 timestamp = block.timestamp;
        prices[asset] = PriceData({ price: price, updatedAt: timestamp });

        emit PriceUpdated(asset, price, timestamp);
    }

    /// @notice Updates the maximum permitted age of an oracle price.
    function setMaxPriceAge(uint256 newMaxPriceAge) external onlyOwner {
        if (newMaxPriceAge == 0 || newMaxPriceAge > MAX_ALLOWED_PRICE_AGE) {
            revert InvalidMaxPriceAge();
        }

        uint256 previousAge = maxPriceAge;
        maxPriceAge = newMaxPriceAge;

        emit MaxPriceAgeUpdated(previousAge, newMaxPriceAge);
    }

    /// @inheritdoc IPriceOracle
    function getPrice(address asset) external view returns (uint256 price, uint256 updatedAt) {
        if (asset == address(0)) revert InvalidAsset();

        PriceData memory data = prices[asset];
        if (data.updatedAt == 0) revert UnsupportedAsset();
        if (data.updatedAt > block.timestamp) revert FuturePriceTimestamp();
        if (block.timestamp - data.updatedAt > maxPriceAge) revert StalePrice();

        return (data.price, data.updatedAt);
    }
}
