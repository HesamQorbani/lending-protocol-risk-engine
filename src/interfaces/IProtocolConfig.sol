// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @notice Read-only interface for the protocol's risk parameters.
interface IProtocolConfig {
    function maxLtv() external view returns (uint256);

    function liquidationThreshold() external view returns (uint256);

    function closeFactor() external view returns (uint256);

    function liquidationBonus() external view returns (uint256);
}
