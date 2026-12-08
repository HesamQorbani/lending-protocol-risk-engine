// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";

import { IPriceOracle } from "../../src/interfaces/IPriceOracle.sol";
import { IProtocolConfig } from "../../src/interfaces/IProtocolConfig.sol";
import { ProtocolConfig } from "../../src/ProtocolConfig.sol";
import { RiskEngine } from "../../src/RiskEngine.sol";

contract MockPriceOracle is IPriceOracle {
    mapping(address asset => uint256 price) public prices;

    function setPrice(address asset, uint256 price) external {
        prices[asset] = price;
    }

    function getPrice(address asset) external view returns (uint256 price, uint256 updatedAt) {
        price = prices[asset];
        updatedAt = block.timestamp;
        require(price != 0, "PRICE_NOT_SET");
    }
}

contract MockERC20Metadata {
    uint8 private immutable _decimals;

    constructor(uint8 decimals_) {
        _decimals = decimals_;
    }

    function decimals() external view returns (uint8) {
        return _decimals;
    }
}

contract MockTokenWithoutDecimals { }

contract MockProtocolConfig is IProtocolConfig {
    uint256 public override maxLtv;
    uint256 public override liquidationThreshold;
    uint256 public override closeFactor;
    uint256 public override liquidationBonus;

    constructor(uint256 maxLtv_, uint256 liquidationThreshold_) {
        maxLtv = maxLtv_;
        liquidationThreshold = liquidationThreshold_;
        closeFactor = 0.5e18;
        liquidationBonus = 0.05e18;
    }
}

contract RiskEngineTest is Test {
    MockPriceOracle internal oracle;
    ProtocolConfig internal config;
    RiskEngine internal riskEngine;

    MockERC20Metadata internal collateralToken;
    MockERC20Metadata internal debtToken;

    uint256 internal constant WAD = 1e18;
    uint256 internal constant COLLATERAL_PRICE = 2_000 * WAD;
    uint256 internal constant DEBT_PRICE = WAD;

    function setUp() public {
        vm.warp(1 days);

        oracle = new MockPriceOracle();
        config = new ProtocolConfig(address(this));

        collateralToken = new MockERC20Metadata(18);
        debtToken = new MockERC20Metadata(6);

        oracle.setPrice(address(collateralToken), COLLATERAL_PRICE);
        oracle.setPrice(address(debtToken), DEBT_PRICE);

        riskEngine = new RiskEngine(
            address(oracle), address(collateralToken), address(debtToken), address(config)
        );
    }

    function test_CalculatesCollateralValue() public view {
        assertEq(riskEngine.getCollateralValue(1 ether), 2_000 * WAD);
    }

    function test_CalculatesDebtValueWithSixDecimals() public view {
        assertEq(riskEngine.getDebtValue(1_000e6), 1_000 * WAD);
    }

    function test_CalculatesMaximumBorrowAmount() public view {
        // $2,000 collateral * 75% LTV = $1,500 debt capacity.
        assertEq(riskEngine.getMaxBorrowAmount(1 ether), 1_500e6);
    }

    function test_CalculatesHealthFactor() public view {
        // ($2,000 * 80% liquidation threshold) / $1,000 debt = 1.6.
        assertEq(riskEngine.getHealthFactor(1 ether, 1_000e6), 16e17);
    }

    function test_ZeroDebtHasMaximumHealthFactor() public view {
        assertEq(riskEngine.getHealthFactor(1 ether, 0), type(uint256).max);
    }

    function test_BorrowAllowedWithinLtv() public view {
        assertTrue(riskEngine.isBorrowAllowed(1 ether, 1_500e6));
    }

    function test_BorrowRejectedAboveLtv() public view {
        assertFalse(riskEngine.isBorrowAllowed(1 ether, 1_501e6));
    }

    function test_WithdrawalAllowedWhenRemainingCollateralIsSufficient() public view {
        assertTrue(riskEngine.isWithdrawalAllowed(1 ether, 1_000e6));
    }

    function test_WithdrawalRejectedWhenRemainingCollateralIsInsufficient() public view {
        // $1,000 remaining collateral supports only $750 debt at 75% LTV.
        assertFalse(riskEngine.isWithdrawalAllowed(0.5 ether, 1_000e6));
    }

    function test_PositionIsLiquidatableBelowThreshold() public view {
        // $2,000 collateral * 80% = $1,600; $1,601 debt is above that.
        assertTrue(riskEngine.isLiquidatable(1 ether, 1_601e6));
    }

    function test_PositionIsNotLiquidatableAtThreshold() public view {
        assertFalse(riskEngine.isLiquidatable(1 ether, 1_600e6));
    }

    function test_ZeroDebtIsNeverLiquidatable() public view {
        assertFalse(riskEngine.isLiquidatable(0, 0));
    }

    function test_ReadsRiskParametersFromProtocolConfig() public view {
        assertEq(riskEngine.maxLtv(), 75e16);
        assertEq(riskEngine.liquidationThreshold(), 80e16);
    }

    function test_RiskParametersUpdateDynamically() public {
        config.setRiskParameters(60e16, 80e16, 50e16, 5e16);

        assertEq(riskEngine.maxLtv(), 60e16);
        assertEq(riskEngine.getMaxBorrowAmount(1 ether), 1_200e6);
    }

    function test_LiquidationThresholdUpdatesDynamically() public {
        config.setRiskParameters(75e16, 85e16, 50e16, 5e16);

        assertEq(riskEngine.liquidationThreshold(), 85e16);
        assertEq(riskEngine.getHealthFactor(1 ether, 1_000e6), 17e17);
    }

    function test_TokenDecimalsAreReadFromTokenContracts() public view {
        assertEq(riskEngine.collateralDecimals(), 18);
        assertEq(riskEngine.debtDecimals(), 6);
    }

    function test_RevertWhen_TokenDecimalsExceedEighteen() public {
        MockERC20Metadata invalidToken = new MockERC20Metadata(19);

        vm.expectRevert(RiskEngine.InvalidTokenDecimals.selector);
        new RiskEngine(address(oracle), address(invalidToken), address(debtToken), address(config));
    }

    function test_RevertWhen_TokenDoesNotImplementDecimals() public {
        MockTokenWithoutDecimals invalidToken = new MockTokenWithoutDecimals();

        vm.expectRevert(RiskEngine.InvalidTokenDecimals.selector);
        new RiskEngine(address(oracle), address(invalidToken), address(debtToken), address(config));
    }

    function test_RevertWhen_RiskParametersAreInvalid() public {
        MockProtocolConfig invalidConfig = new MockProtocolConfig(80e16, 80e16);

        vm.expectRevert(RiskEngine.InvalidRiskParameters.selector);
        new RiskEngine(
            address(oracle), address(collateralToken), address(debtToken), address(invalidConfig)
        );
    }

    function test_RevertWhen_OracleAddressIsZero() public {
        vm.expectRevert(RiskEngine.InvalidAddress.selector);
        new RiskEngine(address(0), address(collateralToken), address(debtToken), address(config));
    }

    function test_RevertWhen_CollateralAddressIsZero() public {
        vm.expectRevert(RiskEngine.InvalidAddress.selector);
        new RiskEngine(address(oracle), address(0), address(debtToken), address(config));
    }

    function test_RevertWhen_DebtAddressIsZero() public {
        vm.expectRevert(RiskEngine.InvalidAddress.selector);
        new RiskEngine(address(oracle), address(collateralToken), address(0), address(config));
    }

    function test_RevertWhen_ConfigAddressIsZero() public {
        vm.expectRevert(RiskEngine.InvalidAddress.selector);
        new RiskEngine(address(oracle), address(collateralToken), address(debtToken), address(0));
    }

    function test_RevertWhen_CollateralAndDebtAssetsAreIdentical() public {
        vm.expectRevert(RiskEngine.InvalidAssetPair.selector);
        new RiskEngine(
            address(oracle), address(collateralToken), address(collateralToken), address(config)
        );
    }
}
