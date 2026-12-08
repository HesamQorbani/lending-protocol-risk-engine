// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { PriceOracle } from "../../src/PriceOracle.sol";

contract PriceOracleBoundaryTest is Test {
    PriceOracle internal oracle;

    address internal constant ASSET = address(0xBEEF);
    uint256 internal constant WAD = 1e18;

    function setUp() public {
        vm.warp(1_800_000_000);
        oracle = new PriceOracle(address(this));
    }

    function test_RevertWhen_GetPriceUsesZeroAddress() public {
        vm.expectRevert(PriceOracle.InvalidAsset.selector);
        oracle.getPrice(address(0));
    }

    function test_RevertWhen_PriceTimestampIsInTheFuture() public {
        oracle.setPrice(ASSET, WAD);

        vm.warp(block.timestamp - 1);

        vm.expectRevert(PriceOracle.FuturePriceTimestamp.selector);
        oracle.getPrice(ASSET);
    }
}
