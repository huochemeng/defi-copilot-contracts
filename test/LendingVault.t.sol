// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {LendingVault} from "../src/LendingVault.sol";
import {MockPriceOracle} from "../src/PriceOracle.sol";
import {MockUSDC} from "../src/MockUSDC.sol";

contract LendingVaultTest is Test {
    LendingVault vault;
    MockPriceOracle oracle;
    MockUSDC usdc;

    address alice = makeAddr("alice"); // 借款人
    address bob = makeAddr("bob"); // 清算人
    address lp = makeAddr("lp"); // 池子流动性提供者

    uint256 constant ETH_PRICE = 3000e8; // 3000 USD, 8 decimals

    function setUp() public {
        usdc = new MockUSDC();
        oracle = new MockPriceOracle(ETH_PRICE);
        vault = new LendingVault(address(usdc), address(oracle));

        // 池子注入 1,000,000 USDC 流动性
        usdc.mint(lp, 1_000_000e6);
        vm.startPrank(lp);
        usdc.transfer(address(vault), 1_000_000e6);
        vm.stopPrank();

        vm.deal(alice, 10 ether);
    }

    // ---- 存款 / 借款 ----

    function testDepositAndBorrowAtMaxLtv() public {
        vm.startPrank(alice);
        vault.depositEth{value: 1 ether}(); // 抵押价值 3000 USD

        vault.borrow(2400e6); // 80% LTV，恰好允许
        assertEq(vault.getHealthFactor(alice), 1e18);

        vm.expectRevert(bytes("LV: unhealthy position"));
        vault.borrow(1e6); // 再借 1 USDC 超限
        vm.stopPrank();
    }

    function testBorrowFailsWhenPoolEmpty() public {
        // 新部署一个没有注入流动性的池子
        LendingVault emptyVault = new LendingVault(address(usdc), address(oracle));
        address poor = makeAddr("poor");
        vm.deal(poor, 1 ether);

        vm.startPrank(poor);
        emptyVault.depositEth{value: 1 ether}();
        vm.expectRevert(bytes("LV: insufficient pool"));
        emptyVault.borrow(100e6);
        vm.stopPrank();
    }

    function testRepayReducesDebt() public {
        vm.startPrank(alice);
        vault.depositEth{value: 1 ether}();
        vault.borrow(2400e6);
        usdc.approve(address(vault), 1000e6);
        vault.repay(1000e6);

        (uint256 ethDeposited, uint256 debt) = vault.positions(alice);
        assertEq(ethDeposited, 1 ether);
        assertEq(debt, 1400e6);
        // 还款后：maxBorrow 仍为 2400e6，健康因子 = 2400e6 * 1e18 / 1400e6
        assertEq(vault.getHealthFactor(alice), uint256(2400e6) * 1e18 / 1400e6);
        vm.stopPrank();
    }

    // ---- 提款 ----

    function testWithdrawFailsWhenUnhealthy() public {
        vm.startPrank(alice);
        vault.depositEth{value: 1 ether}();
        vault.borrow(2400e6);

        // 借满后无法再提款（会跌破健康因子）
        vm.expectRevert(bytes("LV: unhealthy position"));
        vault.withdrawEth(0.1 ether);

        // 还清后可提款
        usdc.approve(address(vault), 2400e6);
        vault.repay(2400e6);
        vault.withdrawEth(1 ether);
        vm.stopPrank();
    }

    // ---- 清算 ----

    function testLiquidationFlow() public {
        vm.startPrank(alice);
        vault.depositEth{value: 1 ether}();
        vault.borrow(2400e6); // 借满
        vm.stopPrank();

        // ETH 价格从 3000 跌到 2700：抵押价值 2700 USD，maxBorrow 2160 < 债务 2400
        oracle.setPrice(2700e8);
        assertLt(vault.getHealthFactor(alice), 1e18);

        // bob 全额清算：替 alice 偿还全部 2400 USDC
        uint256 expectedReward = uint256(2400e6) * 1e30 * 110 / (2700e8 * 1e10 * 100);
        usdc.mint(bob, 3000e6);
        vm.startPrank(bob);
        usdc.approve(address(vault), 3000e6);
        vault.liquidate(alice, 2400e6);
        vm.stopPrank();

        // alice 债务清零，抵押品被拿走 reward
        (uint256 ethLeft, uint256 debtLeft) = vault.positions(alice);
        assertEq(debtLeft, 0);
        assertEq(ethLeft, 1 ether - expectedReward);
        assertEq(bob.balance, expectedReward);
    }

    function testPartialLiquidation() public {
        vm.startPrank(alice);
        vault.depositEth{value: 1 ether}();
        vault.borrow(2400e6);
        vm.stopPrank();

        // 价格跌到 2000：抵押价值 2000 USD，maxBorrow 1600 < 债务 2400
        oracle.setPrice(2000e8);

        usdc.mint(bob, 3000e6);
        vm.startPrank(bob);
        usdc.approve(address(vault), 3000e6);
        vault.liquidate(alice, 1200e6); // 只清算一半债务
        vm.stopPrank();

        (, uint256 debtLeft) = vault.positions(alice);
        assertEq(debtLeft, 1200e6);
        // 清算后 alice 剩余抵押 0.34 ETH，价值 680 USD，仍不健康
        assertLt(vault.getHealthFactor(alice), 1e18);
    }

    function testCannotLiquidateHealthyPosition() public {
        vm.startPrank(alice);
        vault.depositEth{value: 1 ether}();
        vault.borrow(2000e6); // 健康
        vm.stopPrank();

        usdc.mint(bob, 3000e6);
        vm.startPrank(bob);
        usdc.approve(address(vault), 3000e6);
        vm.expectRevert(bytes("LV: not liquidatable"));
        vault.liquidate(alice, 1000e6);
        vm.stopPrank();
    }

    function testCannotOverLiquidate() public {
        vm.startPrank(alice);
        vault.depositEth{value: 1 ether}();
        vault.borrow(2400e6);
        vm.stopPrank();

        // 价格暴跌到 500：全额清算的奖励超过 alice 全部抵押品（等价于真实协议的 close factor 限制）
        oracle.setPrice(500e8);

        usdc.mint(bob, 3000e6);
        vm.startPrank(bob);
        usdc.approve(address(vault), 3000e6);
        vm.expectRevert(bytes("LV: reward exceeds collateral"));
        vault.liquidate(alice, 2400e6);
        vm.stopPrank();
    }
}
