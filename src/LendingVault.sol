// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IPriceOracle} from "./interfaces/IPriceOracle.sol";

interface IERC20 {
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
    function balanceOf(address account) external view returns (uint256);
}

/// @title LendingVault
/// @notice 简化版借贷协议（练习 / 黑客松 Demo 向）：
///         - 抵押原生 ETH，借出 USDC（6 位小数）
///         - 健康因子 = maxBorrow * 1e18 / debt，低于 1e18 即可被清算
///         - 清算人替借款人偿还债务，按 110% 价值拿走抵押 ETH
///         教学用途：无利率、无重入锁、无坏账处理，非生产级
contract LendingVault {
    // ---- 协议参数 ----
    uint256 public constant LTV = 80; // 借款上限：抵押价值的 80%
    uint256 public constant LIQUIDATION_BONUS = 10; // 清算人拿走 110% 价值的抵押品

    IERC20 public immutable usdc;
    IPriceOracle public immutable oracle;

    // ---- 状态 ----
    uint256 public totalDepositedEth;
    uint256 public totalDebtUsdc;

    struct Position {
        uint256 depositedEth; // wei
        uint256 debtUsdc; // 6 decimals
    }
    mapping(address => Position) public positions;

    // ---- 事件（清算机器人依赖这些事件维护仓位表）----
    event Deposited(address indexed user, uint256 amount);
    event Withdrawn(address indexed user, uint256 amount);
    event Borrowed(address indexed borrower, uint256 amount);
    event Repaid(address indexed borrower, uint256 amount);
    event Liquidated(
        address indexed borrower,
        address indexed liquidator,
        uint256 debtRepaid,
        uint256 ethReward
    );

    constructor(address usdc_, address oracle_) {
        usdc = IERC20(usdc_);
        oracle = IPriceOracle(oracle_);
    }

    receive() external payable {
        _deposit(msg.value, msg.sender);
    }

    // ---- 存款 / 提款 ----
    function depositEth() external payable {
        _deposit(msg.value, msg.sender);
    }

    function withdrawEth(uint256 amount) external {
        Position storage p = positions[msg.sender];
        require(p.depositedEth >= amount, "LV: insufficient collateral");
        p.depositedEth -= amount;
        totalDepositedEth -= amount;
        _requireHealthy(msg.sender);
        (bool ok,) = payable(msg.sender).call{value: amount}("");
        require(ok, "LV: eth transfer failed");
        emit Withdrawn(msg.sender, amount);
    }

    // ---- 借款 / 还款 ----
    function borrow(uint256 amountUsdc) external {
        require(usdc.balanceOf(address(this)) >= amountUsdc, "LV: insufficient pool");
        positions[msg.sender].debtUsdc += amountUsdc;
        totalDebtUsdc += amountUsdc;
        _requireHealthy(msg.sender);
        require(usdc.transfer(msg.sender, amountUsdc), "LV: usdc transfer failed");
        emit Borrowed(msg.sender, amountUsdc);
    }

    function repay(uint256 amountUsdc) external {
        Position storage p = positions[msg.sender];
        require(p.debtUsdc >= amountUsdc, "LV: repay exceeds debt");
        p.debtUsdc -= amountUsdc;
        totalDebtUsdc -= amountUsdc;
        require(usdc.transferFrom(msg.sender, address(this), amountUsdc), "LV: usdc transfer failed");
        emit Repaid(msg.sender, amountUsdc);
    }

    // ---- 清算 ----
    /// @notice 健康因子跌破 1 时，任何人可替借款人偿还债务并拿走打折抵押品
    /// @param borrower 被清算人
    /// @param repayAmountUsdc 愿意代为偿还的 USDC 数量（不超过借款人债务）
    function liquidate(address borrower, uint256 repayAmountUsdc) external {
        Position storage p = positions[borrower];
        require(p.debtUsdc > 0, "LV: no debt");
        require(repayAmountUsdc > 0 && repayAmountUsdc <= p.debtUsdc, "LV: bad amount");
        require(getHealthFactor(borrower) < 1e18, "LV: not liquidatable");

        // 一步式：repay * 1e30 * (100+BONUS) / (price * 1e10 * 100)，避免多次除法精度损失
        uint256 ethReward = repayAmountUsdc * 1e30 * (100 + LIQUIDATION_BONUS)
            / (oracle.getEthUsdPrice() * 1e10 * 100);
        require(ethReward <= p.depositedEth, "LV: reward exceeds collateral");

        p.debtUsdc -= repayAmountUsdc;
        p.depositedEth -= ethReward;
        totalDebtUsdc -= repayAmountUsdc;
        totalDepositedEth -= ethReward;

        require(usdc.transferFrom(msg.sender, address(this), repayAmountUsdc), "LV: usdc transfer failed");
        (bool ok,) = payable(msg.sender).call{value: ethReward}("");
        require(ok, "LV: eth transfer failed");

        emit Liquidated(borrower, msg.sender, repayAmountUsdc, ethReward);
    }

    // ---- 视图 ----
    /// @return 抵押品价值，USDC 6 位小数
    function collateralValue(address user) public view returns (uint256) {
        uint256 eth = positions[user].depositedEth;
        return eth * oracle.getEthUsdPrice() / 1e20;
    }

    function getMaxBorrow(address user) public view returns (uint256) {
        return collateralValue(user) * LTV / 100;
    }

    /// @return 健康因子，1e18 精度；>= 1e18 健康，< 1e18 可清算
    function getHealthFactor(address user) public view returns (uint256) {
        uint256 debt = positions[user].debtUsdc;
        if (debt == 0) return type(uint256).max;
        return getMaxBorrow(user) * 1e18 / debt;
    }

    // ---- 内部 ----
    function _requireHealthy(address user) internal view {
        uint256 debt = positions[user].debtUsdc;
        if (debt > 0) {
            require(getHealthFactor(user) >= 1e18, "LV: unhealthy position");
        }
    }

    function _deposit(uint256 amount, address user) internal {
        positions[user].depositedEth += amount;
        totalDepositedEth += amount;
        emit Deposited(user, amount);
    }
}
