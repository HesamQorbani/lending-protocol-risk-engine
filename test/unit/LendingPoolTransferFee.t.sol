// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { ERC20 } from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

import { LendingPool } from "../../src/LendingPool.sol";
import { RiskEngine } from "../../src/RiskEngine.sol";
import { ProtocolConfig } from "../../src/ProtocolConfig.sol";
import { InterestRateModel } from "../../src/InterestRateModel.sol";
import { IPriceOracle } from "../../src/interfaces/IPriceOracle.sol";

contract TransferFeeToken is ERC20 {
    uint8 private immutable _tokenDecimals;
    uint256 public immutable feeBps;
    bool public feeEnabled;

    constructor(string memory name_, string memory symbol_, uint8 decimals_, uint256 feeBps_)
        ERC20(name_, symbol_)
    {
        require(feeBps_ <= 10_000, "Invalid fee");
        _tokenDecimals = decimals_;
        feeBps = feeBps_;
    }

    function decimals() public view override returns (uint8) {
        return _tokenDecimals;
    }

    function mint(address account, uint256 amount) external {
        _mint(account, amount);
    }

    function setFeeEnabled(bool enabled) external {
        feeEnabled = enabled;
    }

    function _update(address from, address to, uint256 value) internal override {
        if (feeEnabled && from != address(0) && to != address(0)) {
            uint256 fee = (value * feeBps) / 10_000;

            super._update(from, to, value - fee);

            if (fee != 0) {
                super._update(from, address(0), fee);
            }
        } else {
            super._update(from, to, value);
        }
    }
}

contract TransferFeeMockOracle is IPriceOracle {
    function getPrice(address) external view returns (uint256 price, uint256 updatedAt) {
        return (1e18, block.timestamp);
    }
}

contract LendingPoolTransferFeeTest is Test {
    TransferFeeToken internal debtToken;
    TransferFeeToken internal collateralToken;

    TransferFeeMockOracle internal oracle;
    ProtocolConfig internal config;
    InterestRateModel internal rateModel;
    RiskEngine internal riskEngine;
    LendingPool internal pool;

    address internal alice = makeAddr("alice");

    uint256 internal constant INITIAL_CASH = 500e6;
    uint256 internal constant INITIAL_COLLATERAL = 100e18;
    uint256 internal constant FEE_BPS = 100;

    function setUp() public {
        debtToken = new TransferFeeToken("Debt Token", "DEBT", 6, FEE_BPS);
        collateralToken = new TransferFeeToken("Collateral Token", "COL", 18, FEE_BPS);

        oracle = new TransferFeeMockOracle();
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
        collateralToken.mint(alice, 1_000e18);

        vm.startPrank(alice);
        debtToken.approve(address(pool), type(uint256).max);
        collateralToken.approve(address(pool), type(uint256).max);
        vm.stopPrank();
    }

    function _provideLiquidity() internal {
        vm.prank(alice);
        pool.supply(INITIAL_CASH, alice);
    }

    function _provideCollateral() internal {
        vm.prank(alice);
        pool.depositCollateral(INITIAL_COLLATERAL, alice);
    }

    function _openBorrowPosition() internal {
        _provideLiquidity();
        _provideCollateral();

        vm.prank(alice);
        pool.borrow(50e6, alice);
    }

    function test_RevertWhen_SupplyReceivesTransferFee() public {
        debtToken.setFeeEnabled(true);

        uint256 balanceBefore = debtToken.balanceOf(alice);

        vm.expectRevert(LendingPool.UnsupportedTransferFee.selector);

        vm.prank(alice);
        pool.supply(100e6, alice);

        assertEq(pool.totalAssets(), 0);
        assertEq(debtToken.balanceOf(alice), balanceBefore);
    }

    function test_RevertWhen_WithdrawTransfersFeeToReceiver() public {
        _provideLiquidity();

        uint256 sharesBefore = pool.balanceOf(alice);
        uint256 assetsBefore = pool.totalAssets();

        debtToken.setFeeEnabled(true);

        vm.expectRevert(LendingPool.UnsupportedTransferFee.selector);

        vm.prank(alice);
        pool.withdraw(100e6, alice, alice);

        assertEq(pool.balanceOf(alice), sharesBefore);
        assertEq(pool.totalAssets(), assetsBefore);
    }

    function test_RevertWhen_DepositCollateralReceivesTransferFee() public {
        collateralToken.setFeeEnabled(true);

        vm.expectRevert(LendingPool.UnsupportedTransferFee.selector);

        vm.prank(alice);
        pool.depositCollateral(100e18, alice);

        assertEq(pool.collateralBalance(alice), 0);
    }

    function test_RevertWhen_WithdrawCollateralTransfersFee() public {
        _provideCollateral();

        uint256 collateralBefore = pool.collateralBalance(alice);

        collateralToken.setFeeEnabled(true);

        vm.expectRevert(LendingPool.UnsupportedTransferFee.selector);

        vm.prank(alice);
        pool.withdrawCollateral(10e18, alice, alice);

        assertEq(pool.collateralBalance(alice), collateralBefore);
    }

    function test_RevertWhen_BorrowTransfersFeeToReceiver() public {
        _provideLiquidity();
        _provideCollateral();

        uint256 cashBefore = pool.totalAssets();

        debtToken.setFeeEnabled(true);

        vm.expectRevert(LendingPool.UnsupportedTransferFee.selector);

        vm.prank(alice);
        pool.borrow(50e6, alice);

        assertEq(pool.borrowShares(alice), 0);
        assertEq(pool.totalAssets(), cashBefore);
    }

    function test_RevertWhen_RepayReceivesTransferFee() public {
        _openBorrowPosition();

        uint256 sharesBefore = pool.borrowShares(alice);
        uint256 debtBefore = pool.totalDebt();

        debtToken.setFeeEnabled(true);

        vm.expectRevert(LendingPool.UnsupportedTransferFee.selector);

        vm.prank(alice);
        pool.repay(50e6, alice);

        assertEq(pool.borrowShares(alice), sharesBefore);
        assertEq(pool.totalDebt(), debtBefore);
    }
}
