// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { PriceOracle } from "../../src/PriceOracle.sol";

contract PriceOracleTest is Test {
    PriceOracle internal oracle;

    address internal constant OWNER = address(0xA11CE);
    address internal constant ASSET = address(0xBEEF);
    address internal constant OTHER_ASSET = address(0xCAFE);

    uint256 internal constant WAD = 1e18;

    function setUp() public {
        vm.warp(1_800_000_000);
        oracle = new PriceOracle(OWNER);
    }

    function test_SetAndReadPrice() public {
        vm.prank(OWNER);
        oracle.setPrice(ASSET, 2_000 * WAD);

        (uint256 price, uint256 updatedAt) = oracle.getPrice(ASSET);

        assertEq(price, 2_000 * WAD);
        assertEq(updatedAt, block.timestamp);
    }

    function test_RevertWhen_AssetIsUnsupported() public {
        vm.expectRevert(PriceOracle.UnsupportedAsset.selector);
        oracle.getPrice(OTHER_ASSET);
    }

    function test_RevertWhen_PriceIsZero() public {
        vm.prank(OWNER);
        vm.expectRevert(PriceOracle.InvalidPrice.selector);
        oracle.setPrice(ASSET, 0);
    }

    function test_RevertWhen_AssetAddressIsZero() public {
        vm.prank(OWNER);
        vm.expectRevert(PriceOracle.InvalidAsset.selector);
        oracle.setPrice(address(0), WAD);
    }

    function test_RevertWhen_PriceIsStale() public {
        vm.prank(OWNER);
        oracle.setPrice(ASSET, WAD);

        vm.warp(block.timestamp + oracle.maxPriceAge() + 1);

        vm.expectRevert(PriceOracle.StalePrice.selector);
        oracle.getPrice(ASSET);
    }

    function test_PriceIsValidAtMaximumAge() public {
        vm.prank(OWNER);
        oracle.setPrice(ASSET, WAD);

        vm.warp(block.timestamp + oracle.maxPriceAge());

        (uint256 price,) = oracle.getPrice(ASSET);
        assertEq(price, WAD);
    }

    function test_OnlyOwnerCanSetPrice() public {
        vm.expectRevert();
        oracle.setPrice(ASSET, WAD);
    }

    function test_OnlyOwnerCanChangeMaxPriceAge() public {
        vm.expectRevert();
        oracle.setMaxPriceAge(2 hours);
    }

    function test_OwnerCanChangeMaxPriceAge() public {
        vm.prank(OWNER);
        oracle.setMaxPriceAge(2 hours);

        assertEq(oracle.maxPriceAge(), 2 hours);
    }

    function test_RevertWhen_MaxPriceAgeIsInvalid() public {
        vm.startPrank(OWNER);

        vm.expectRevert(PriceOracle.InvalidMaxPriceAge.selector);
        oracle.setMaxPriceAge(0);

        vm.expectRevert(PriceOracle.InvalidMaxPriceAge.selector);
        oracle.setMaxPriceAge(2 days);

        vm.stopPrank();
    }
}
