# defi-copilot-contracts

黑客松练习项目的智能合约部分：**简化版 DeFi 借贷协议**（demo 级，教学用途，非生产级）。

- 抵押原生 **ETH**，借出 **USDC**（Mock，6 位小数）
- 配套一个 Go 清算机器人（见主项目 `bot/`），监听事件并自动清算
- 技术栈：Solidity + Foundry

## 合约清单

| 合约 | 说明 |
|---|---|
| `src/LendingVault.sol` | 主合约：存款 / 取款 / 借款 / 还款 / 清算 |
| `src/MockUSDC.sol` | 最小 ERC20 实现（6 位小数，可随意 mint，测试用） |
| `src/PriceOracle.sol` | 预言机接口 + Mock 实现（owner 可手动改价，8 位精度） |
| `src/interfaces/IPriceOracle.sol` | 预言机接口定义 |

## 协议参数

| 参数 | 值 | 含义 |
|---|---|---|
| LTV | 80% | 最多可借出抵押品价值的 80% |
| 清算奖励 | 10% | 清算人偿还债务后按 110% 价值拿走抵押 ETH |
| 利率 | 无 | 简化版不计算利息 |
| 重入锁 | 无 | 教学用途，生产级需加 ReentrancyGuard |

## 核心机制

### 健康因子

```
healthFactor = maxBorrow * 1e18 / debt
maxBorrow    = collateralValue * LTV / 100
collateralValue = depositedEth(wei) * ethPrice(8 decimals) / 1e20
```

- `>= 1e18`：仓位健康
- `< 1e18`：可被任何人清算

### 清算流程

1. 任何人调用 `liquidate(borrower, repayAmountUsdc)`，替借款人偿还部分/全部债务
2. 作为回报，拿走价值 = `还款额 × 110%` 的抵押 ETH
3. 清算触发前提：借款人健康因子 < 1，且还款额不超过其债务

### 事件（清算机器人的数据来源）

```solidity
event Deposited(address indexed user, uint256 amount);
event Withdrawn(address indexed user, uint256 amount);
event Borrowed(address indexed borrower, uint256 amount);
event Repaid(address indexed borrower, uint256 amount);
event Liquidated(address indexed borrower, address indexed liquidator, uint256 debtRepaid, uint256 ethReward);
```

Go 机器人从创世块回放这五个事件即可重建全部仓位表，链上状态是唯一事实来源。

## 快速开始

### 环境要求

- [Foundry](https://book.getfoundry.sh/)（forge / cast / anvil）

### 跑测试

```powershell
forge test          # 8 个测试全部通过
forge test -vvvv    # 完整 trace（调试用）
```

### 本地部署

```powershell
# 终端 1：启动本地链
anvil

# 终端 2：部署（DEPLOYER_KEY 用 anvil 打印的第 0 号账户私钥，注意带 0x 前缀）
$env:DEPLOYER_KEY = "0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80"
forge script script/Deploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast
```

部署脚本会：部署三个合约 → 给池子注入 1,000,000 USDC 流动性 → 打印合约地址。

### 验证部署

```powershell
cast call <USDC地址> "balanceOf(address)(uint256)" <Vault地址> --rpc-url http://127.0.0.1:8545
# 预期返回 1000000000000（= 100 万 USDC）
```

## 测试覆盖

`test/LendingVault.t.sol` 共 8 个测试：

| 测试 | 覆盖点 |
|---|---|
| testDepositAndBorrowAtMaxLtv | 顶格借款（80% LTV），再借超限被拒 |
| testBorrowFailsWhenPoolEmpty | 池子无流动性时借款被拒 |
| testRepayReducesDebt | 还款减少债务、恢复借款能力 |
| testWithdrawFailsWhenUnhealthy | 取款压破健康因子被拒 |
| testLiquidationFlow | 完整清算流程 |
| testPartialLiquidation | 部分清算 |
| testCannotLiquidateHealthyPosition | 健康仓位不可清算 |
| testCannotOverLiquidate | 奖励超抵押品被拒 |

## 目录结构

```
contracts/
├── src/            # 合约源码
├── script/         # 部署脚本（Deploy.s.sol）
├── test/           # Foundry 测试
├── lib/forge-std/  # Foundry 标准库（作为普通文件提交，非子模块）
├── foundry.toml    # Foundry 配置
└── remappings.txt  # 依赖重定向
```

## 版本管理

- 版本用 **git tag** 管理：`v1.0.0` = 当前 demo 版
- v2 直接在本目录演进，v1 永久冻结在 tag 上
- 随时查看 v1：`git worktree add ../contracts-v1 v1.0.0`

## 已知简化（对比真实协议）

- 无利率（真实协议债务会随时间增长）
- 无重入锁、无 Ownable 权限控制
- 预言机为手动 Mock，无价格聚合/时间加权
- 清算奖励固定 10%，无动态系数、无协议罚金
