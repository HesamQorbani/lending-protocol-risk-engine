// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { ERC20 } from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

import { LendingPool } from "../../src/LendingPool.sol";
import { RiskEngine } from "../../src/RiskEngine.sol";
import { ProtocolConfig } from "../../src/ProtocolConfig.sol";
import { InterestRateModel } from "../../src/InterestRateModel.sol";
import { IPriceOracle } from "../../src/interfaces/IPriceOracle.sol";

contract EdgeCaseToken is ERC20 {
    uint8 private immutable tokenDecimals;

    constructor(string memory name_, string memory symbol_, uint8 decimals_) ERC20(name_, symbol_) {
        tokenDecimals = decimals_;
    }

    function decimals() public view override returns (uint8) {
        return tokenDecimals;
    }

    function mint(address account, uint256 amount) external {
        _mint(account, amount);
    }
}

contract EdgeCaseOracle is IPriceOracle {
    function getPrice(address) external view returns (uint256 price, uint256 updatedAt) {
        return (1e18, block.timestamp);
    }
}

contract LendingPoolEdgeCasesTest is Test {
    EdgeCaseToken internal debtToken;
    EdgeCaseToken internal collateralToken;
    EdgeCaseOracle internal oracle;

    ProtocolConfig internal config;
    InterestRateModel internal rateModel;
    RiskEngine internal riskEngine;
    LendingPool internal pool;

    address internal alice = makeAddr("alice");

    function setUp() public {
        debtToken = new EdgeCaseToken("Debt", "DEBT", 6);
        collateralToken = new EdgeCaseToken("Collateral", "COL", 18);
        oracle = new EdgeCaseOracle();

        config = new ProtocolConfig(address(this));
        rateModel = new InterestRateModel(0.8e18, 0.02e18, 0.1e18, 1e18);

        riskEngine = new RiskEngine(
            address(oracle), address(collateralToken), address(debtToken), address(config)
        );

        pool = new LendingPool(
            address(debtToken),
            address(collateralToken),
            address(riskEngine),
            address(rateModel),
            address(config)
        );

        debtToken.mint(alice, 1_000e6);

        vm.prank(alice);
        debtToken.approve(address(pool), type(uint256).max);
    }

    function test_ConvertToAssetsReturnsZeroForZeroShares() public view {
        assertEq(pool.convertToAssets(0), 0);
    }

    function test_ConvertToAssetsAfterInitialSupply() public {
        vm.prank(alice);
        uint256 shares = pool.supply(100e6, alice);

        uint256 expectedAssets = shares * (pool.totalAssets() + pool.VIRTUAL_ASSETS())
            / (pool.totalSupply() + pool.VIRTUAL_SHARES());

        assertEq(pool.convertToAssets(shares), expectedAssets);
        assertGt(pool.convertToAssets(shares), 0);
    }

    function test_ConvertToAssetsIsMonotonic() public {
        vm.prank(alice);
        pool.supply(100e6, alice);

        uint256 assetsForSmallAmount = pool.convertToAssets(10e6);
        uint256 assetsForLargeAmount = pool.convertToAssets(20e6);

        assertLe(assetsForSmallAmount, assetsForLargeAmount);
    }

    function test_RevertWhen_ConstructorDebtTokenIsZero() public {
        vm.expectRevert(LendingPool.InvalidAddress.selector);

        new LendingPool(
            address(0),
            address(collateralToken),
            address(riskEngine),
            address(rateModel),
            address(config)
        );
    }

    function test_RevertWhen_ConstructorDependencyHasNoCode() public {
        address noCodeAddress = address(0xBEEF);

        vm.expectRevert(LendingPool.InvalidAddress.selector);

        new LendingPool(
            noCodeAddress,
            address(collateralToken),
            address(riskEngine),
            address(rateModel),
            address(config)
        );
    }

    function test_RevertWhen_RiskEngineUsesDifferentAssetPair() public {
        EdgeCaseToken anotherCollateral = new EdgeCaseToken("Another Collateral", "ACOL", 18);

        RiskEngine mismatchedRiskEngine = new RiskEngine(
            address(oracle), address(anotherCollateral), address(debtToken), address(config)
        );

        vm.expectRevert(LendingPool.InvalidAssetPair.selector);

        new LendingPool(
            address(debtToken),
            address(collateralToken),
            address(mismatchedRiskEngine),
            address(rateModel),
            address(config)
        );
    }
}
