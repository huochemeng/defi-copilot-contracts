// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IPriceOracle} from "./interfaces/IPriceOracle.sol";

/// @notice Mock 预言机：手动设置价格，供练习与本地测试使用
contract MockPriceOracle is IPriceOracle {
    address public owner;
    uint256 private price; // 8 decimals

    constructor(uint256 initialPrice) {
        owner = msg.sender;
        price = initialPrice;
    }

    function setPrice(uint256 newPrice) external {
        require(msg.sender == owner, "MPO: not owner");
        price = newPrice;
    }

    function getEthUsdPrice() external view returns (uint256) {
        return price;
    }
}
