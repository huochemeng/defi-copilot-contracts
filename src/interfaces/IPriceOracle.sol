// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @notice 价格预言机接口
interface IPriceOracle {
    /// @notice 返回 ETH/USD 价格，8 位小数（例如 3000 美元 -> 3000e8）
    function getEthUsdPrice() external view returns (uint256);
}
