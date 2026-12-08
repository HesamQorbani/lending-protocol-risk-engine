// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";

import { IPriceOracle } from "../../src/interfaces/IPriceOracle.sol";
import { IProtocolConfig } from "../../src/interfaces/IProtocolConfig.sol";
import { RiskEngine } from "../../src/RiskEngine.sol";

contract ZeroTimestampOracle is IPriceOracle {
    mapping(address asset => uint256 price) internal prices;

    function setPrice(address asset, uint256 price) external {
        prices[asset] = price;
    }

    function getPrice(address asset) external view returns (uint256 price, uint256 updatedAt) {
        price = prices[asset];
        updatedAt = 0;
    }
}

contract ConfigurableOracle is IPriceOracle {
    uint256 public price;
    uint256 public updatedAt;

    constructor(uint256 price_, uint256 updatedAt_) {
        price = price_;
        updatedAt = updatedAt_;
    }

    function getPrice(address) external view returns (uint256, uint256) {
        return (price, updatedAt);
    }
}

contract RiskEngineEdgeToken {
    uint8 internal immutable tokenDecimals;

    constructor(uint8 decimals_) {
        tokenDecimals = decimals_;
    }

    function decimals() external view returns (uint8) {
        return tokenDecimals;
    }
}

contract RiskEngineEdgeConfig is IProtocolConfig {
    uint256 public constant override maxLtv = 75e16;
    uint256 public constant override liquidationThreshold = 80e16;
    uint256 public constant override closeFactor = 50e16;
    uint256 public constant override liquidationBonus = 5e16;
}

contract RiskEngineEdgeCasesTest is Test {
    uint256 internal constant WAD = 1e18;

    ZeroTimestampOracle internal oracle;
    RiskEngine internal riskEngine;

    RiskEngineEdgeToken internal collateralToken;
    RiskEngineEdgeToken internal debtToken;

    function setUp() public {
        vm.warp(1 days);

        oracle = new ZeroTimestampOracle();

        collateralToken = new RiskEngineEdgeToken(18);
        debtToken = new RiskEngineEdgeToken(6);

        oracle.setPrice(address(collateralToken), 2_000 * WAD);
        oracle.setPrice(address(debtToken), WAD);

        RiskEngineEdgeConfig config = new RiskEngineEdgeConfig();

        riskEngine = new RiskEngine(
            address(oracle), address(collateralToken), address(debtToken), address(config)
        );
    }

    function _deployWithOracle(IPriceOracle testOracle) internal returns (RiskEngine) {
        RiskEngineEdgeConfig config = new RiskEngineEdgeConfig();

        return new RiskEngine(
            address(testOracle), address(collateralToken), address(debtToken), address(config)
        );
    }

    function test_RevertWhen_CollateralPriceTimestampIsZero() public {
        vm.expectRevert(RiskEngine.InvalidOracleTimestamp.selector);

        riskEngine.getCollateralValue(1 ether);
    }

    function test_RevertWhen_DebtPriceTimestampIsZero() public {
        vm.expectRevert(RiskEngine.InvalidOracleTimestamp.selector);

        riskEngine.getDebtValue(1_000e6);
    }

    function test_RevertWhen_MaxBorrowValueUsesZeroTimestamp() public {
        vm.expectRevert(RiskEngine.InvalidOracleTimestamp.selector);

        riskEngine.getMaxBorrowValue(1 ether);
    }

    function test_RevertWhen_MaxBorrowAmountUsesZeroTimestamp() public {
        vm.expectRevert(RiskEngine.InvalidOracleTimestamp.selector);

        riskEngine.getMaxBorrowAmount(1 ether);
    }

    function test_RevertWhen_OracleReturnsZeroPrice() public {
        ConfigurableOracle invalidOracle = new ConfigurableOracle(0, block.timestamp);
        RiskEngine engine = _deployWithOracle(invalidOracle);

        vm.expectRevert(RiskEngine.InvalidOraclePrice.selector);

        engine.getDebtValue(1_000e6);
    }

    function test_RevertWhen_OracleReturnsFutureTimestamp() public {
        ConfigurableOracle invalidOracle = new ConfigurableOracle(WAD, block.timestamp + 1);

        RiskEngine engine = _deployWithOracle(invalidOracle);

        vm.expectRevert(RiskEngine.InvalidOracleTimestamp.selector);

        engine.getDebtValue(1_000e6);
    }

    function test_RevertWhen_OracleAddressHasNoCode() public {
        RiskEngineEdgeConfig config = new RiskEngineEdgeConfig();

        vm.expectRevert(RiskEngine.InvalidAddress.selector);

        new RiskEngine(
            address(0xBEEF), address(collateralToken), address(debtToken), address(config)
        );
    }
}
