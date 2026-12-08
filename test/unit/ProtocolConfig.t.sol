// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";

import { ProtocolConfig } from "../../src/ProtocolConfig.sol";

contract ProtocolConfigTest is Test {
    uint256 private constant WAD = 1e18;

    address private constant OWNER = address(0xA11CE);
    address private constant NEW_OWNER = address(0xB0B);
    address private constant ATTACKER = address(0xBAD);

    ProtocolConfig private config;

    function setUp() public {
        config = new ProtocolConfig(OWNER);
    }

    // ------------------------------------------------------------
    // Constructor and default values
    // ------------------------------------------------------------

    function test_ConstructorSetsDefaultRiskParameters() public view {
        assertEq(config.owner(), OWNER);

        assertEq(config.maxLtv(), 0.75e18);
        assertEq(config.liquidationThreshold(), 0.8e18);
        assertEq(config.closeFactor(), 0.5e18);
        assertEq(config.liquidationBonus(), 0.05e18);
    }

    function test_RevertWhenInitialOwnerIsZero() public {
        vm.expectRevert(
            abi.encodeWithSelector(bytes4(keccak256("OwnableInvalidOwner(address)")), address(0))
        );

        new ProtocolConfig(address(0));
    }

    // ------------------------------------------------------------
    // Valid parameter updates
    // ------------------------------------------------------------

    function test_UpdatesAllRiskParameters() public {
        vm.prank(OWNER);

        config.setRiskParameters(0.6e18, 0.7e18, 0.4e18, 0.03e18);

        assertEq(config.maxLtv(), 0.6e18);
        assertEq(config.liquidationThreshold(), 0.7e18);
        assertEq(config.closeFactor(), 0.4e18);
        assertEq(config.liquidationBonus(), 0.03e18);
    }

    function test_AcceptsMaximumValidBoundaryValues() public {
        vm.prank(OWNER);

        config.setRiskParameters(1, WAD, WAD, 0.1e18);

        assertEq(config.maxLtv(), 1);
        assertEq(config.liquidationThreshold(), WAD);
        assertEq(config.closeFactor(), WAD);
        assertEq(config.liquidationBonus(), 0.1e18);
    }

    function test_AcceptsZeroLiquidationBonus() public {
        vm.prank(OWNER);

        config.setRiskParameters(0.5e18, 0.7e18, 0.5e18, 0);

        assertEq(config.liquidationBonus(), 0);
    }

    function test_EmitsRiskParametersUpdated() public {
        uint256 newMaxLtv = 0.6e18;
        uint256 newThreshold = 0.7e18;
        uint256 newCloseFactor = 0.4e18;
        uint256 newBonus = 0.03e18;

        vm.expectEmit(false, false, false, true, address(config));

        emit ProtocolConfig.RiskParametersUpdated(newMaxLtv, newThreshold, newCloseFactor, newBonus);

        vm.prank(OWNER);

        config.setRiskParameters(newMaxLtv, newThreshold, newCloseFactor, newBonus);
    }

    // ------------------------------------------------------------
    // Invalid risk parameters
    // ------------------------------------------------------------

    function test_RevertWhenMaxLtvIsZero() public {
        vm.expectRevert(ProtocolConfig.InvalidRiskParameters.selector);

        vm.prank(OWNER);

        config.setRiskParameters(0, 0.8e18, 0.5e18, 0.05e18);

        _assertDefaultParameters();
    }

    function test_RevertWhenMaxLtvEqualsLiquidationThreshold() public {
        vm.expectRevert(ProtocolConfig.InvalidRiskParameters.selector);

        vm.prank(OWNER);

        config.setRiskParameters(0.8e18, 0.8e18, 0.5e18, 0.05e18);

        _assertDefaultParameters();
    }

    function test_RevertWhenMaxLtvExceedsLiquidationThreshold() public {
        vm.expectRevert(ProtocolConfig.InvalidRiskParameters.selector);

        vm.prank(OWNER);

        config.setRiskParameters(0.9e18, 0.8e18, 0.5e18, 0.05e18);

        _assertDefaultParameters();
    }

    function test_RevertWhenLiquidationThresholdExceedsWad() public {
        vm.expectRevert(ProtocolConfig.InvalidRiskParameters.selector);

        vm.prank(OWNER);

        config.setRiskParameters(0.75e18, 1.01e18, 0.5e18, 0.05e18);

        _assertDefaultParameters();
    }

    function test_RevertWhenCloseFactorIsZero() public {
        vm.expectRevert(ProtocolConfig.InvalidRiskParameters.selector);

        vm.prank(OWNER);

        config.setRiskParameters(0.75e18, 0.8e18, 0, 0.05e18);

        _assertDefaultParameters();
    }

    function test_RevertWhenCloseFactorExceedsWad() public {
        vm.expectRevert(ProtocolConfig.InvalidRiskParameters.selector);

        vm.prank(OWNER);

        config.setRiskParameters(0.75e18, 0.8e18, 1.01e18, 0.05e18);

        _assertDefaultParameters();
    }

    function test_RevertWhenLiquidationBonusExceedsMaximum() public {
        vm.expectRevert(ProtocolConfig.LiquidationBonusTooHigh.selector);

        vm.prank(OWNER);

        config.setRiskParameters(0.75e18, 0.8e18, 0.5e18, 0.100000000000000001e18);

        _assertDefaultParameters();
    }

    // ------------------------------------------------------------
    // Access control
    // ------------------------------------------------------------

    function test_RevertWhenNonOwnerUpdatesParameters() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                bytes4(keccak256("OwnableUnauthorizedAccount(address)")), ATTACKER
            )
        );

        vm.prank(ATTACKER);

        config.setRiskParameters(0.6e18, 0.7e18, 0.4e18, 0.03e18);

        _assertDefaultParameters();
    }

    function test_UsesTwoStepOwnershipTransfer() public {
        vm.prank(OWNER);
        config.transferOwnership(NEW_OWNER);

        assertEq(config.owner(), OWNER);
        assertEq(config.pendingOwner(), NEW_OWNER);

        vm.prank(NEW_OWNER);
        config.acceptOwnership();

        assertEq(config.owner(), NEW_OWNER);
        assertEq(config.pendingOwner(), address(0));

        vm.expectRevert(
            abi.encodeWithSelector(bytes4(keccak256("OwnableUnauthorizedAccount(address)")), OWNER)
        );

        vm.prank(OWNER);

        config.setRiskParameters(0.6e18, 0.7e18, 0.4e18, 0.03e18);
    }

    // ------------------------------------------------------------
    // Internal test helpers
    // ------------------------------------------------------------

    function _assertDefaultParameters() internal view {
        assertEq(config.maxLtv(), 0.75e18);
        assertEq(config.liquidationThreshold(), 0.8e18);
        assertEq(config.closeFactor(), 0.5e18);
        assertEq(config.liquidationBonus(), 0.05e18);
    }
}
