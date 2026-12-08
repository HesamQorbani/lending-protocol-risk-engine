// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @notice Provides normalized asset prices for the lending protocol.
interface IPriceOracle {
    /// @notice Returns an asset price normalized to 18 decimals and its update timestamp.
    /// @dev The timestamp is a Unix timestamp in seconds.
    /// @dev Implementations must revert for unsupported assets, zero prices, or stale price data.
    /// @dev Consumers should independently reject zero or future timestamps.
    function getPrice(address asset) external view returns (uint256 price, uint256 updatedAt);
}
