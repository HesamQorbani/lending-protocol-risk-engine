// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { ERC20 } from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

import { LendingPool } from "../../src/LendingPool.sol";
import { RiskEngine } from "../../src/RiskEngine.sol";
import { ProtocolConfig } from "../../src/ProtocolConfig.sol";
import { IPriceOracle } from "../../src/interfaces/IPriceOracle.sol";
import { IInterestRateModel } from "../../src/interfaces/IInterestRateModel.sol";

contract SupplyBoundaryToken is ERC20 {
    uint8 private immutable _tokenDecimals;

    constructor(string memory name_, string memory symbol_, uint8 decimals_) ERC20(name_, symbol_) {
        _tokenDecimals = decimals_;
    }

    function decimals() public view override returns (uint8) {
        return _tokenDecimals;
    }

    function mint(address account, uint256 amount) external {
        _mint(account, amount);
    }
}

contract SupplyBoundaryOracle is IPriceOracle {
    function getPrice(address) external view returns (uint256 price, uint256 updatedAt) {
        return (1e18, block.timestamp);
    }
}

contract SupplyBoundaryRateModel is IInterestRateModel {
    function getBorrowRate(uint256) external pure returns (uint256 rateWad) {
        return 5e18;
    }
}

contract LendingPoolSupplyBoundaryTest is Test {
    SupplyBoundaryToken internal debtToken;
    SupplyBoundaryToken internal collateralToken;

    SupplyBoundaryOracle internal oracle;
    SupplyBoundaryRateModel internal rateModel;

    ProtocolConfig internal config;
    RiskEngine internal riskEngine;
    LendingPool internal pool;

    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");

    uint256 internal constant MAX_BORROW_RATE = 5e18;

    function setUp() public {
        debtToken = new SupplyBoundaryToken("Debt Token", "DEBT", 6);
        collateralToken = new SupplyBoundaryToken("Collateral Token", "COL", 18);

        oracle = new SupplyBoundaryOracle();
        rateModel = new SupplyBoundaryRateModel();
        config = new ProtocolConfig(address(this));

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
        debtToken.mint(bob, 1_000e6);
        collateralToken.mint(alice, 100e18);

        vm.prank(alice);
        debtToken.approve(address(pool), type(uint256).max);

        vm.prank(bob);
        debtToken.approve(address(pool), type(uint256).max);

        vm.prank(alice);
        collateralToken.approve(address(pool), type(uint256).max);

        assertEq(pool.currentBorrowRate(), MAX_BORROW_RATE);
    }

    function test_RevertWhen_SupplyMintsZeroSharesAfterExtremeInterestAccrual() public {
        vm.prank(alice);
        pool.supply(100e6, alice);

        vm.prank(alice);
        pool.depositCollateral(100e18, alice);

        vm.prank(alice);
        pool.borrow(50e6, alice);

        // Compound the maximum permitted rate over 18 yearly accrual periods.
        for (uint256 i; i < 18; ++i) {
            vm.warp(vm.getBlockTimestamp() + 365 days);
            pool.accrueInterest();
        }

        assertGt(pool.totalAssets() + 1, pool.totalSupply() + 1e6);

        uint256 cashBefore = pool.accountedCash();
        uint256 sharesBefore = pool.balanceOf(bob);

        // One unit is the smallest debt-token amount (6 decimals).
        vm.expectRevert(LendingPool.ZeroShares.selector);

        vm.prank(bob);
        pool.supply(1, bob);

        assertEq(pool.accountedCash(), cashBefore);
        assertEq(pool.balanceOf(bob), sharesBefore);
    }
}
