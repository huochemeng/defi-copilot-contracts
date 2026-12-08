// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {LendingVault} from "../src/LendingVault.sol";
import {MockPriceOracle} from "../src/PriceOracle.sol";
import {MockUSDC} from "../src/MockUSDC.sol";

/// @notice 本地/测试网一键部署：MockUSDC + MockPriceOracle + LendingVault，
///         并向池子注入 1,000,000 USDC 流动性。
contract Deploy is Script {
    function run() external {
        uint256 deployerKey = vm.envUint("DEPLOYER_KEY");
        address deployer = vm.addr(deployerKey);

        vm.startBroadcast(deployerKey);

        MockUSDC usdc = new MockUSDC();
        MockPriceOracle oracle = new MockPriceOracle(3000e8); // 3000 USD, 8 decimals
        LendingVault vault = new LendingVault(address(usdc), address(oracle));

        // 注入流动性：deployer 铸 1,000,000 USDC 存入池子
        usdc.mint(deployer, 1_000_000e6);
        usdc.transfer(address(vault), 1_000_000e6);

        vm.stopBroadcast();

        console.log("USDC   :", address(usdc));
        console.log("Oracle :", address(oracle));
        console.log("Vault  :", address(vault));
    }
}
