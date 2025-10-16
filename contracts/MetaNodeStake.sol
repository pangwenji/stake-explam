pragma solidity ^0.8.0;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/utils/Address.sol";
import "@openzeppelin/contracts/utils/math/Math.sol";

import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";

import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/token/ERC20/ERC20Upgradeable.sol";

contract MetaNodeToken is
    Initializable,
    UUPSUpgradeable,
    PausableUpgradeable,
    AccessControlUpgradeable,
    ERC20Upgradeable
{
    // constructor() ERC20("MetaNodeToken","MetaNode"){
    //     _mint(msg.sender,10000000*1_000_000_000_000_000_000);
    // }

    using SafeERC20 for IERC20;
    using Address for address;
    using Math for uint256;

    bytes32 public constant ADMIN_ROLE = keccak256("admin_role");
    bytes32 public constant UPGRADE_ROLE = keccak256("upgrade_role");
    uint256 public constant ETH_PID = 0;

    // ************************************** 数据结构 **************************************
    /*
基本上，在任何时间点，用户有权获得的但尚未分发的 MetaNode 数量为：

待发放 MetaNode = (user.stAmount * pool.accMetaNodePerST) - user.finishedMetaNode

每当用户向池中存入或提取质押代币时，会发生以下情况：
1. 更新池的 `accMetaNodePerST`（以及 `lastRewardBlock`）。
2. 用户收到发送到其地址的待发放 MetaNode。
3. 更新用户的 `stAmount`。
4. 更新用户的 `finishedMetaNode`。
*/

    struct Pool {
        // 质押代币的地址
        address stTokenAddress;
        // 不同资金池所占的权重
        uint256 poolWeight;
        // MetaNodes 分配发生的最后一个区块号（针对池）
        uint256 lastRewardBlock;
        // 池的每个质押代币累积的 MetaNodes
        uint256 accMetaNodePerST;
        // 质押代币总量
        uint256 stTokenAmount;
        // 最小存入金额
        uint256 minDepositAmount;
        // 解质押锁定区块数
        uint256 unstakeLockedBlocks;
    }

    struct UnstakeRequest {
        // 请求提取金额
        uint256 amount;
        // 请求提取金额可释放的区块
        uint256 unlockBlocks;
    }

    struct User {
        // 用户提供的质押代币数量
        uint256 stAmount;
        // 已分发的 MetaNodes 给用户（最终 MetaNode 得到的数量）
        uint256 finishedMetaNode;
        // 待领取的 MetaNodes（当前可取数量）
        uint256 pendingMetaNode;
        // 解质押请求列表
        UnstakeRequest[] requests;
    }
    // === 主体===
    uint256 public startBlock;

    uint256 public endBlock;

    uint256 public MetaNodePerBlock;

    bool public withdrawPaused;

    bool public claimPaused;

    IERC20 public MetaNode;

    uint256 public totalPoolWeight;

    Pool[] public pool;

    mapping(uint256 => mapping(address => User)) public user;

    /**
       设置MetaNode token address 基本信息 
     */

    // ************************************** EVENT **************************************

    event SetMetaNode(IERC20 indexed MetaNode);

    event PauseWithdraw();

    event UnpauseWithdraw();

    event PauseClaim();

    event UnpauseClaim();

    event SetStartBlock(uint256 indexed startBlock);

    event SetEndBlock(uint256 indexed endBlock);

    event SetMetaNodePerBlock(uint256 indexed MetaNodePerBlock);

    event AddPool(
        address indexed stTokenAddress,
        uint256 indexed poolWeight,
        uint256 indexed lastRewardBlock,
        uint256 minDepositAmount,
        uint256 unstakeLockedBlocks
    );

    event UpdatePoolInfo(
        uint256 indexed poolId,
        uint256 indexed minDepositAmount,
        uint256 indexed unstakeLockedBlocks
    );

    event SetPoolWeight(
        uint256 indexed poolId,
        uint256 indexed poolWeight,
        uint256 totalPoolWeight
    );

    event UpdatePool(
        uint256 indexed poolId,
        uint256 indexed lastRewardBlock,
        uint256 totalMetaNode
    );

    event Deposit(address indexed user, uint256 indexed poolId, uint256 amount);

    event RequestUnstake(
        address indexed user,
        uint256 indexed poolId,
        uint256 amount
    );

    event Withdraw(
        address indexed user,
        uint256 indexed poolId,
        uint256 amount,
        uint256 indexed blockNumber
    );

    event Claim(
        address indexed user,
        uint256 indexed poolId,
        uint256 MetaNodeReward
    );

    // ************************************** MODIFIER **************************************

    modifier checkPid(uint256 _pid) {
        require(_pid < pool.length, "invalid pid");
        _;
    }

    modifier whenNotClaimPaused() {
        require(!claimPaused, "claim is paused");
        _;
    }

    modifier whenNotWithdrawPaused() {
        require(!withdrawPaused, "withdraw is paused");
        _;
    }

    /**
     * @notice 设置MetaNode代币地址。部署时设置基本信息
     */
    function initialize(
        IERC20 _MetaNode,
        uint256 _startBlock,
        uint256 _endBlock,
        uint256 _MetaNodePerBlock
    ) public initializer {
        require(
            _startBlock <= _endBlock && _MetaNodePerBlock > 0,
            "invalid parameters"
        );

//         | 代码                                                                                 | 作用                                         |
// | ---------------------------------------------------------------------------------- | ------------------------------------------ |
// | `initializer`                                                                      | OpenZeppelin 的修饰符，确保 `initialize()` 只执行一次。 |
// | `require(_startBlock <= _endBlock && _MetaNodePerBlock > 0, "invalid parameters")` | 参数校验，防止配置错误。                               |
// | `__AccessControl_init()`                                                           | 初始化访问控制模块（角色系统）。                           |
// | `__UUPSUpgradeable_init()`                                                         | 初始化 UUPS 升级模块。                             |
// | `_grantRole(DEFAULT_ADMIN_ROLE, msg.sender)`                                       | 设置合约部署者为超级管理员。                             |
// | `_grantRole(UPGRADE_ROLE, msg.sender)`                                             | 设置部署者有合约升级权限。                              |
// | `_grantRole(ADMIN_ROLE, msg.sender)`                                               | 设置部署者有管理员权限（管理参数等）。                        |
// | `setMetaNode(_MetaNode)`                                                           | 设置 MetaNode 代币地址（调用下面的函数）。                 |
// | `startBlock`, `endBlock`, `MetaNodePerBlock`                                       | 设置挖矿开始区块、结束区块、每个区块产出量。                     |


        __AccessControl_init();
        __UUPSUpgradeable_init();
        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(UPGRADE_ROLE, msg.sender);
        _grantRole(ADMIN_ROLE, msg.sender);

        setMetaNode(_MetaNode);

        startBlock = _startBlock;
        endBlock = _endBlock;
        MetaNodePerBlock = _MetaNodePerBlock;
    }


// 当执行 upgradeTo() 时，系统会自动调用 _authorizeUpgrade()；
// 如果这里没权限控制，任何人都能升级合约；
// 因此使用 onlyRole(UPGRADE_ROLE) 限制只有升级角色可以执行。

    function _authorizeUpgrade(
        address newImplementation
    ) internal override onlyRole(UPGRADE_ROLE) {}

    // ************************************** ADMIN FUNCTION **************************************

    //@notice 设置MetaNode代币地址。仅可由管理员调用

// 设置（或更新）MetaNode 奖励代币的合约地址；
// 只有拥有 ADMIN_ROLE 的账户才能调用；
// 每次修改都会触发事件 SetMetaNode（方便链上追踪）。

    function setMetaNode(IERC20 _MetaNode) public onlyRole(ADMIN_ROLE) {
        MetaNode = _MetaNode;
// 、、链上记录一次“MetaNode 代币地址被修改”的日志，方便以后在区块链上追踪或监听。
        emit SetMetaNode(MetaNode);
    }

    /**
     * @notice 暂停提现功能。仅管理员可调用
     */
    function pauseWithdraw() public onlyRole(ADMIN_ROLE) {
        require(!withdrawPaused, "withdraw has been already paused");

        withdrawPaused = true;
    //   弹出 区块链上会记录下这次操作的时间、操作者地址等信息。
        emit PauseWithdraw();
    }

    /**
     * notice 恢复提现功能。仅管理员可调用
     */
    function unpauseWithdraw() public onlyRole(ADMIN_ROLE) {
        require(withdrawPaused, "withdraw has been already unpaused");

        withdrawPaused = false;
      //区块链上记录这次操作，方便前端监听或审计
        emit UnpauseWithdraw();
    }

    /**
     *notice 暂停领取功能。仅管理员可调用
     */
// 这是一个区块链事件，会在链上记录日志，方便前端或监控系统监听到“管理员暂停了领取功能”的操作。

// 一般在前端或区块浏览器中，你可以看到该事件的触发记录。

    function pauseClaim() public onlyRole(ADMIN_ROLE) {
        require(!claimPaused, "claim has been already paused");

        claimPaused = true;

        emit PauseClaim();
    }

    /**
     *
@notice 恢复领取功能。仅管理员可调用
     */
    function unpauseClaim() public onlyRole(ADMIN_ROLE) {
        require(claimPaused, "claim has been already unpaused");

        claimPaused = false;

// 将这次“恢复领取功能”的动作记录到链上日志。
// 区块浏览器、前端或监控系统可以监听这个事件；

        emit UnpauseClaim();
    }

    /**
     *  @notice 更新质押起始区块号。仅管理员可调用
     */
    function setStartBlock(uint256 _startBlock) public onlyRole(ADMIN_ROLE) {
        require(
            _startBlock <= endBlock,
            "start block must be smaller than end block"
        );

        startBlock = _startBlock;

        emit SetStartBlock(_startBlock);
    }

    /**
     * @notice 更新质押结束区块号。仅管理员可调用
     */
    function setEndBlock(uint256 _endBlock) public onlyRole(ADMIN_ROLE) {
        require(
            startBlock <= _endBlock,
            "start block must be smaller than end block"
        );

        endBlock = _endBlock;

        emit SetEndBlock(_endBlock);
    }

    /**
     * @notice 更新每个区块的MetaNode奖励金额。仅管理员可调用
     * @param newRewardPerBlock 新的每区块奖励金额（以最小单位wei计）
     */
    function setMetaNodePerBlock(
        uint256 _MetaNodePerBlock
    ) public onlyRole(ADMIN_ROLE) {
        require(_MetaNodePerBlock > 0, "invalid parameter");

        MetaNodePerBlock = _MetaNodePerBlock;

        emit SetMetaNodePerBlock(_MetaNodePerBlock);
    }

    /**
@notice 向质押池添加新质押资产。仅管理员可调用
@warning 禁止重复添加相同质押资产，否则会导致MetaNode奖励分配异常
     */
    function addPool(
        address _stTokenAddress,
        uint256 _poolWeight,
        uint256 _minDepositAmount,
        uint256 _unstakeLockedBlocks,
        bool _withUpdate
    ) public onlyRole(ADMIN_ROLE) {
        // Default the first pool to be ETH pool, so the first pool must be added with stTokenAddress = address(0x0)
        if (pool.length > 0) {
            require(
                _stTokenAddress != address(0x0),
                "invalid staking token address"
            );
        } else {
            require(
                _stTokenAddress == address(0x0),
                "invalid staking token address"
            );
        }
        // allow the min deposit amount equal to 0
        //require(_minDepositAmount > 0, "invalid min deposit amount");
        require(_unstakeLockedBlocks > 0, "invalid withdraw locked blocks");
        require(block.number < endBlock, "Already ended");

        if (_withUpdate) {
            massUpdatePools();
        }

        uint256 lastRewardBlock = block.number > startBlock
            ? block.number
            : startBlock;
        totalPoolWeight = totalPoolWeight + _poolWeight;

        pool.push(
            Pool({
                stTokenAddress: _stTokenAddress,
                poolWeight: _poolWeight,
                lastRewardBlock: lastRewardBlock,
                accMetaNodePerST: 0,
                stTokenAmount: 0,
                minDepositAmount: _minDepositAmount,
                unstakeLockedBlocks: _unstakeLockedBlocks
            })
        );

        emit AddPool(
            _stTokenAddress,
            _poolWeight,
            lastRewardBlock,
            _minDepositAmount,
            _unstakeLockedBlocks
        );
    }

    /**
     * @notice 更新指定质押池的参数（最小存款金额和解锁区块数）。仅管理员可调用
     */
    function updatePool(
        uint256 _pid,
        uint256 _minDepositAmount,
        uint256 _unstakeLockedBlocks
    ) public onlyRole(ADMIN_ROLE) checkPid(_pid) {
        pool[_pid].minDepositAmount = _minDepositAmount;
        pool[_pid].unstakeLockedBlocks = _unstakeLockedBlocks;

        emit UpdatePoolInfo(_pid, _minDepositAmount, _unstakeLockedBlocks);
    }

    /**
     *  * @notice 更新指定质押池的权重。仅管理员可调用
     */
    function setPoolWeight(
        uint256 _pid,
        uint256 _poolWeight,
        bool _withUpdate
    ) public onlyRole(ADMIN_ROLE) checkPid(_pid) {
        require(_poolWeight > 0, "invalid pool weight");

        if (_withUpdate) {
            massUpdatePools();
        }

        totalPoolWeight = totalPoolWeight - pool[_pid].poolWeight + _poolWeight;
        pool[_pid].poolWeight = _poolWeight;
  
        emit SetPoolWeight(_pid, _poolWeight, totalPoolWeight);
    }

    // ************************************** QUERY FUNCTION **************************************

    /**
     * @notice 获取质押池的总数量

     */
    function poolLength() external view returns (uint256) {
        return pool.length;
    }
    /**

@notice 计算指定区块范围内的奖励乘数（左闭右开区间）
@param _from 起始区块号（包含）
@param _to 结束区块号（不包含）
@return 该区块区间的奖励乘数值
@dev 典型用法示例：getMultiplier(pool_.lastRewardBlock, block.number).tryMul(pool_.poolWeight);
*/
    function getMultiplier(
        uint256 _from,
        uint256 _to
    ) public view returns (uint256 multiplier) {
        require(_from <= _to, "invalid block");
        if (_from < startBlock) {
            _from = startBlock;
        }
        if (_to > endBlock) {
            _to = endBlock;
        }
        require(_from <= _to, "end block must be greater than start block");
        bool success;
        (success, multiplier) = (_to - _from).tryMul(MetaNodePerBlock);
        require(success, "multiplier overflow");
    }

    /**

@notice 获取用户在资金池中待领取的MetaNode奖励数量
@dev 用于查询用户在当前质押池中尚未提取的MetaNode代币奖励
*/
    function pendingMetaNode(
        uint256 _pid,
        address _user
    ) external view checkPid(_pid) returns (uint256) {
        return pendingMetaNodeByBlockNumber(_pid, _user, block.number);
    }
    /**

@notice 按区块号查询用户在资金池中待领取的MetaNode数量
*/
    // （说明：该注释翻译准确传达了区块链智能合约中常见功能，用于查询特定区块高度时用户未提取的质押奖励，符合DeFi领域术语规范）
    function pendingMetaNodeByBlockNumber(
        uint256 _pid,
        address _user,
        uint256 _blockNumber
    ) public view checkPid(_pid) returns (uint256) {
        Pool storage pool_ = pool[_pid];
        User storage user_ = user[_pid][_user];
        uint256 accMetaNodePerST = pool_.accMetaNodePerST;
        uint256 stSupply = pool_.stTokenAmount;

        if (_blockNumber > pool_.lastRewardBlock && stSupply != 0) {
            uint256 multiplier = getMultiplier(
                pool_.lastRewardBlock,
                _blockNumber
            );
            uint256 MetaNodeForPool = (multiplier * pool_.poolWeight) /
                totalPoolWeight;
            accMetaNodePerST =
                accMetaNodePerST +
                (MetaNodeForPool * (1 ether)) /
                stSupply;
        }

        return
            (user_.stAmount * accMetaNodePerST) /
            (1 ether) -
            user_.finishedMetaNode +
            user_.pendingMetaNode;
    }

    /**
     *@notice 获取用户的质押金额
     */
    function stakingBalance(
        uint256 _pid,
        address _user
    ) external view checkPid(_pid) returns (uint256) {
        return user[_pid][_user].stAmount;
    }

    /**

@notice 获取提款金额信息（包含锁定的解押金额和已解锁的解押金额）
*/
    // （说明：该翻译精准处理了区块链领域术语：

    // "withdraw amount"译为"提款金额"符合DeFi场景
    // "locked/unlocked unstake amount"分别译为"锁定的解押金额/已解锁的解押金额"准确反映质押解锁状态
    // 保持智能合约注释标准格式，便于开发者理解
    function withdrawAmount(
        uint256 _pid,
        address _user
    )
        public
        view
        checkPid(_pid)
        returns (uint256 requestAmount, uint256 pendingWithdrawAmount)
    {
        User storage user_ = user[_pid][_user];

        for (uint256 i = 0; i < user_.requests.length; i++) {
            if (user_.requests[i].unlockBlocks <= block.number) {
                pendingWithdrawAmount =
                    pendingWithdrawAmount +
                    user_.requests[i].amount;
            }
            requestAmount = requestAmount + user_.requests[i].amount;
        }
    }

    // ************************************** PUBLIC FUNCTION **************************************

    /**

@notice 更新指定资金池的奖励变量至最新状态
*/
    // 关键点说明：

    // 区块链术语处理：
    // "pool"译为"资金池"而非简单译作"池"，准确反映DeFi场景
    // "reward variables"译为"奖励变量"保持智能合约术语一致性
    // 功能解析：
    // 该函数属于状态更新类操作，典型应用场景包括：
    // a) 质押奖励计算
    // b) 流动性挖矿收益更新
    // c) 代币分发参数同步
    // 技术特征：
    // 公开函数(public)设计允许外部调用
    // 通常需要配合修饰器如：
    // onlyOwner 权限控制
    // updateReward 奖励计算修饰
    // nonReentrant 防重入保护
    // 典型实现逻辑：
    // 计算累计奖励率
    // 更新最后结算区块
    // 同步用户待领取奖励
    // 触发相应事件(如RewardUpdated)
    // 是否需要进一步解释该函数在具体协议(如Uniswap/Compound等)中的实现细节？
    
    function updatePool(uint256 _pid) public checkPid(_pid) {
        Pool storage pool_ = pool[_pid];

        if (block.number <= pool_.lastRewardBlock) {
            return;
        }

        (bool success1, uint256 totalMetaNode) = getMultiplier(pool_.lastRewardBlock, block.number).tryMul(pool_.poolWeight);
        require(success1, "overflow");

        (success1, totalMetaNode) = totalMetaNode.tryDiv(totalPoolWeight);
        require(success1, "overflow");

        uint256 stSupply = pool_.stTokenAmount;
        if (stSupply > 0) {
            (bool success2, uint256 totalMetaNode_) = totalMetaNode.tryMul(1 ether);
            require(success2, "overflow");

            (success2, totalMetaNode_) = totalMetaNode_.tryDiv(stSupply);
            require(success2, "overflow");

            (bool success3, uint256 accMetaNodePerST) = pool_.accMetaNodePerST.tryAdd(totalMetaNode_);
            require(success3, "overflow");
            pool_.accMetaNodePerST = accMetaNodePerST;
        }

        pool_.lastRewardBlock = block.number;

        emit UpdatePool(_pid, pool_.lastRewardBlock, totalMetaNode);
    }


    /**

@notice 更新所有资金池的奖励变量（注意Gas消耗风险）
*/
    // 核心要点说明：

    // 功能定位：
    // 批量操作版本，区别于单池更新函数
    // 典型应用场景：流动性挖矿协议中全局奖励结算
    // 关键风险提示：
    // Gas消耗警告表明该函数可能：
    // a) 包含循环遍历所有资金池的操作
    // b) 涉及复杂的状态计算
    // c) 在池数量多时可能达到区块GasLimit
    // 技术实现建议：
    // 通常需要配合：
    // 分页处理（paginated processing）
    // 链下计算+链上验证模式
    // 紧急停止机制（circuit breaker）
    // 最佳实践：
    // 前端应显示Gas预估
    // 建议添加onlyOwner或时间锁权限控制
    // 可考虑采用累计结算模式减少计算量
    function massUpdatePools() public {
        uint256 length = pool.length;
        for (uint256 pid = 0; pid < length; pid++) {
            updatePool(pid);
        }
    }

    // 这是一个智能合约中关于质押ETH获取节点奖励的函数注释，专业解析如下：

/**

@notice 质押ETH获取MetaNode节点奖励
*/
// 核心功能说明：

// 业务逻辑：
// 实现ETH质押功能
// 与MetaNode节点系统交互
// 触发奖励计算机制
// 技术特点：
// 典型应用于POS节点质押场景
// 需处理：
// ETH转账安全验证
// 质押状态记录
// 奖励系数计算
// 安全注意事项：
// 必须包含重入攻击防护
// 需验证msg.value有效性
// 建议实现质押限额控制
// 典型实现要素：
// 质押事件记录(Staked)
// 质押周期锁定机制
// 奖励发放时间戳检查
// 节点资格验证逻辑
    function depositETH() public payable whenNotPaused {
        Pool storage pool_ = pool[ETH_PID];
        require(
            pool_.stTokenAddress == address(0x0),
            "invalid staking token address"
        );

        uint256 _amount = msg.value;
        require(
            _amount >= pool_.minDepositAmount,
            "deposit amount is too small"
        );

        _deposit(ETH_PID, _amount);
    }

/**
 * @notice 存入质押代币以获取 MetaNode 奖励  
 * 在存入之前，用户需要先授权本合约能够使用或转移他们的质押代币
 *
 * @param _pid       要存入的矿池 ID  
 * @param _amount    要存入的质押代币数量
 */

    function deposit(
        uint256 _pid,
        uint256 _amount
    ) public whenNotPaused checkPid(_pid) {
        require(_pid != 0, "deposit not support ETH staking");
        Pool storage pool_ = pool[_pid];
        require(
            _amount > pool_.minDepositAmount,
            "deposit amount is too small"
        );

        if (_amount > 0) {
            IERC20(pool_.stTokenAddress).safeTransferFrom(
                msg.sender,
                address(this),
                _amount
            );
        }

        _deposit(_pid, _amount);
    }

/**
 * @notice 解除质押（取出质押的代币）
 *
 * @param _pid       要从中提取的矿池 ID  
 * @param _amount    要提取的质押代币数量
 */

    function unstake(
        uint256 _pid,
        uint256 _amount
    ) public whenNotPaused checkPid(_pid) whenNotWithdrawPaused {
        Pool storage pool_ = pool[_pid];
        User storage user_ = user[_pid][msg.sender];

        require(user_.stAmount >= _amount, "Not enough staking token balance");

        updatePool(_pid);

        uint256 pendingMetaNode_ = (user_.stAmount * pool_.accMetaNodePerST) /
            (1 ether) -
            user_.finishedMetaNode;

        if (pendingMetaNode_ > 0) {
            user_.pendingMetaNode = user_.pendingMetaNode + pendingMetaNode_;
        }

        if (_amount > 0) {
            user_.stAmount = user_.stAmount - _amount;
            user_.requests.push(
                UnstakeRequest({
                    amount: _amount,
                    unlockBlocks: block.number + pool_.unstakeLockedBlocks
                })
            );
        }

        pool_.stTokenAmount = pool_.stTokenAmount - _amount;
        user_.finishedMetaNode =
            (user_.stAmount * pool_.accMetaNodePerST) /
            (1 ether);

        emit RequestUnstake(msg.sender, _pid, _amount);
    }

   /**
 * @notice 提取已解锁的可解除质押金额
 *
 * @param _pid       要从中提取的矿池 ID
 */

    function withdraw(
        uint256 _pid
    ) public whenNotPaused checkPid(_pid) whenNotWithdrawPaused {
        Pool storage pool_ = pool[_pid];
        User storage user_ = user[_pid][msg.sender];

        uint256 pendingWithdraw_;
        uint256 popNum_;
        for (uint256 i = 0; i < user_.requests.length; i++) {
            if (user_.requests[i].unlockBlocks > block.number) {
                break;
            }
            pendingWithdraw_ = pendingWithdraw_ + user_.requests[i].amount;
            popNum_++;
        }

        for (uint256 i = 0; i < user_.requests.length - popNum_; i++) {
            user_.requests[i] = user_.requests[i + popNum_];
        }

        for (uint256 i = 0; i < popNum_; i++) {
            user_.requests.pop();
        }

        if (pendingWithdraw_ > 0) {
            if (pool_.stTokenAddress == address(0x0)) {
                _safeETHTransfer(msg.sender, pendingWithdraw_);
            } else {
                IERC20(pool_.stTokenAddress).safeTransfer(
                    msg.sender,
                    pendingWithdraw_
                );
            }
        }

        emit Withdraw(msg.sender, _pid, pendingWithdraw_, block.number);
    }

   /**
 * @notice 领取 MetaNode 代币奖励
 *
 * @param _pid       要从中领取奖励的矿池 ID
 */

    function claim(
        uint256 _pid
    ) public whenNotPaused checkPid(_pid) whenNotClaimPaused {
        Pool storage pool_ = pool[_pid];
        User storage user_ = user[_pid][msg.sender];

        updatePool(_pid);

        uint256 pendingMetaNode_ = (user_.stAmount * pool_.accMetaNodePerST) /
            (1 ether) -
            user_.finishedMetaNode +
            user_.pendingMetaNode;

        if (pendingMetaNode_ > 0) {
            user_.pendingMetaNode = 0;
            _safeMetaNodeTransfer(msg.sender, pendingMetaNode_);
        }

        user_.finishedMetaNode =
            (user_.stAmount * pool_.accMetaNodePerST) /
            (1 ether);

        emit Claim(msg.sender, _pid, pendingMetaNode_);
    }

    // ************************************** 内部函数 **************************************

/**
 * @notice 存入质押代币以获取 MetaNode 奖励
 *
 * @param _pid       要存入的矿池 ID  
 * @param _amount    要存入的质押代币数量
 */

    function _deposit(uint256 _pid, uint256 _amount) internal {
        Pool storage pool_ = pool[_pid];
        User storage user_ = user[_pid][msg.sender];

        updatePool(_pid);

        if (user_.stAmount > 0) {
            // uint256 accST = user_.stAmount.mulDiv(pool_.accMetaNodePerST, 1 ether);
            (bool success1, uint256 accST) = user_.stAmount.tryMul(
                pool_.accMetaNodePerST
            );
            require(success1, "user stAmount mul accMetaNodePerST overflow");
            (success1, accST) = accST.tryDiv(1 ether);
            require(success1, "accST div 1 ether overflow");

            (bool success2, uint256 pendingMetaNode_) = accST.trySub(
                user_.finishedMetaNode
            );
            require(success2, "accST sub finishedMetaNode overflow");

            if (pendingMetaNode_ > 0) {
                (bool success3, uint256 _pendingMetaNode) = user_
                    .pendingMetaNode
                    .tryAdd(pendingMetaNode_);
                require(success3, "user pendingMetaNode overflow");
                user_.pendingMetaNode = _pendingMetaNode;
            }
        }

        if (_amount > 0) {
            (bool success4, uint256 stAmount) = user_.stAmount.tryAdd(_amount);
            require(success4, "user stAmount overflow");
            user_.stAmount = stAmount;
        }

        (bool success5, uint256 stTokenAmount) = pool_.stTokenAmount.tryAdd(
            _amount
        );
        require(success5, "pool stTokenAmount overflow");
        pool_.stTokenAmount = stTokenAmount;

        // user_.finishedMetaNode = user_.stAmount.mulDiv(pool_.accMetaNodePerST, 1 ether);
        (bool success6, uint256 finishedMetaNode) = user_.stAmount.tryMul(
            pool_.accMetaNodePerST
        );
        require(success6, "user stAmount mul accMetaNodePerST overflow");

        (success6, finishedMetaNode) = finishedMetaNode.tryDiv(1 ether);
        require(success6, "finishedMetaNode div 1 ether overflow");

        user_.finishedMetaNode = finishedMetaNode;

        emit Deposit(msg.sender, _pid, _amount);
    }
/**
 * @notice 安全的 MetaNode 转账函数  
 * 用于防止因四舍五入误差导致矿池中 MetaNode 数量不足的情况
 *
 * @param _to        接收 MetaNode 的地址  
 * @param _amount    要转移的 MetaNode 数量
 */

    function _safeMetaNodeTransfer(address _to, uint256 _amount) internal {
        uint256 MetaNodeBal = MetaNode.balanceOf(address(this));

        if (_amount > MetaNodeBal) {
            MetaNode.transfer(_to, MetaNodeBal);
        } else {
            MetaNode.transfer(_to, _amount);
        }
    }

 /**
 * @notice 安全的 ETH 转账函数
 *
 * @param _to        接收 ETH 的地址  
 * @param _amount    要转移的 ETH 数量
 */

    function _safeETHTransfer(address _to, uint256 _amount) internal {
        (bool success, bytes memory data) = address(_to).call{value: _amount}(
            ""
        );

        require(success, "ETH transfer call failed");
        if (data.length > 0) {
            require(
                abi.decode(data, (bool)),
                "ETH transfer operation did not succeed"
            );
        }
    }
}
