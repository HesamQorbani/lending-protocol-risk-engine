// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { ERC20 } from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

import { LendingPool } from "../../src/LendingPool.sol";
import { RiskEngine } from "../../src/RiskEngine.sol";
import { ProtocolConfig } from "../../src/ProtocolConfig.sol";
import { InterestRateModel } from "../../src/InterestRateModel.sol";
import { IPriceOracle } from "../../src/interfaces/IPriceOracle.sol";

contract ReentrancyTestToken is ERC20 {
    uint8 private immutable _tokenDecimals;

    address public callbackTarget;
    bytes public callbackData;

    bool public callbackEnabled;
    bool public callbackAttempted;
    bool public callbackBlocked;

    bytes4 public callbackErrorSelector;

    constructor(uint8 decimals_) ERC20("Callback Token", "CALL") {
        _tokenDecimals = decimals_;
    }

    function decimals() public view override returns (uint8) {
        return _tokenDecimals;
    }

    function mint(address account, uint256 amount) external {
        _mint(account, amount);
    }

    function armCallback(address target, bytes calldata data) external {
        callbackTarget = target;
        callbackData = data;
        callbackEnabled = true;
        callbackAttempted = false;
        callbackBlocked = false;
        callbackErrorSelector = bytes4(0);
    }

    function _update(address from, address to, uint256 value) internal override {
        super._update(from, to, value);

        if (callbackEnabled && from != address(0) && to != address(0)) {
            callbackEnabled = false;
            callbackAttempted = true;

            (bool success, bytes memory returnData) = callbackTarget.call(callbackData);

            callbackBlocked = !success;

            if (!success && returnData.length >= 4) {
                bytes4 selector;

                assembly {
                    selector := mload(add(returnData, 32))
                }

                callbackErrorSelector = selector;
            }
        }
    }
}

contract ReentrancyTestDebtToken is ERC20 {
    constructor() ERC20("Debt Token", "DEBT") { }

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    function mint(address account, uint256 amount) external {
        _mint(account, amount);
    }
}

contract ReentrancyTestOracle is IPriceOracle {
    function getPrice(address) external view returns (uint256 price, uint256 updatedAt) {
        return (1e18, block.timestamp);
    }
}

contract LendingPoolReentrancyTest is Test {
    ReentrancyTestDebtToken internal debtToken;
    ReentrancyTestToken internal collateralToken;

    ReentrancyTestOracle internal oracle;
    ProtocolConfig internal config;
    InterestRateModel internal rateModel;
    RiskEngine internal riskEngine;
    LendingPool internal pool;

    address internal alice = makeAddr("alice");
    address internal attacker = makeAddr("attacker");

    function setUp() public {
        debtToken = new ReentrancyTestDebtToken();
        collateralToken = new ReentrancyTestToken(18);

        oracle = new ReentrancyTestOracle();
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

        collateralToken.mint(alice, 100e18);

        vm.prank(alice);
        collateralToken.approve(address(pool), type(uint256).max);
    }

    function test_ReentrantCollateralDepositIsBlocked() public {
        uint256 depositAmount = 10e18;

        bytes memory reentrantCall = abi.encodeCall(LendingPool.depositCollateral, (1, attacker));

        collateralToken.armCallback(address(pool), reentrantCall);

        vm.prank(alice);
        pool.depositCollateral(depositAmount, alice);

        assertTrue(collateralToken.callbackAttempted());
        assertTrue(collateralToken.callbackBlocked());

        assertEq(
            collateralToken.callbackErrorSelector(),
            bytes4(keccak256("ReentrancyGuardReentrantCall()"))
        );

        assertEq(pool.collateralBalance(alice), depositAmount);
        assertEq(pool.collateralBalance(attacker), 0);
        assertEq(collateralToken.balanceOf(address(pool)), depositAmount);
    }
}
