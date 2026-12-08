// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { ERC20 } from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

import { LendingPool } from "../../src/LendingPool.sol";
import { RiskEngine } from "../../src/RiskEngine.sol";
import { ProtocolConfig } from "../../src/ProtocolConfig.sol";
import { InterestRateModel } from "../../src/InterestRateModel.sol";
import { IPriceOracle } from "../../src/interfaces/IPriceOracle.sol";

contract BoundaryToken is ERC20 {
    uint8 private immutable tokenDecimals;

    constructor(string memory name_, string memory symbol_, uint8 decimals_) ERC20(name_, symbol_) {
        tokenDecimals = decimals_;
    }

    function decimals() public view override returns (uint8) {
        return tokenDecimals;
    }
}

contract BoundaryOracle is IPriceOracle {
    function getPrice(address) external view returns (uint256 price, uint256 updatedAt) {
        return (1e18, block.timestamp);
    }
}

contract LendingPoolBoundaryTest is Test {
    LendingPool internal pool;

    address internal alice = makeAddr("alice");

    function setUp() public {
        BoundaryToken debtToken = new BoundaryToken("Debt", "DEBT", 6);
        BoundaryToken collateralToken = new BoundaryToken("Collateral", "COL", 18);
        BoundaryOracle oracle = new BoundaryOracle();

        ProtocolConfig config = new ProtocolConfig(address(this));
        InterestRateModel rateModel = new InterestRateModel(0.8e18, 0.02e18, 0.1e18, 1e18);

        RiskEngine riskEngine = new RiskEngine(
            address(oracle), address(collateralToken), address(debtToken), address(config)
        );

        pool = new LendingPool(
            address(debtToken),
            address(collateralToken),
            address(riskEngine),
            address(rateModel),
            address(config)
        );
    }

    function test_RevertWhen_WithdrawCollateralAmountIsZero() public {
        vm.expectRevert(LendingPool.ZeroAmount.selector);

        vm.prank(alice);
        pool.withdrawCollateral(0, alice, alice);
    }
}
