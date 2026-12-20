///|
pub struct SolCorpusCase {
  src : String
  expect_err : Int // 0=ok, 1=LexError, 2=ParseError, 3=SemanticError
}

///|
pub fn build_solidity_corpus() -> Array[SolCorpusCase] {
  let vault_contract =
    #|pragma solidity ^0.8.24;
    #|import "./IERC20.sol";
    #|
    #|interface IHook {
    #|    function onDeposit(address caller, uint256 assets) external payable returns (bool);
    #|}
    #|
    #|contract YieldVault {
    #|    struct Position {
    #|        uint128 shares;
    #|        uint64 unlockAt;
    #|        uint32 nonce;
    #|        bool locked;
    #|    }
    #|
    #|    enum VaultState { Active, Paused, Emergency }
    #|
    #|    address public owner;
    #|    uint96 public protocolFeeBps;
    #|    VaultState public state;
    #|    uint256 private _reentrancyGuard;
    #|    mapping(address => Position) public positions;
    #|    mapping(address => mapping(address => uint256)) public allowances;
    #|
    #|    event Deposit(address indexed sender, address indexed receiver, uint256 assets, uint256 shares);
    #|    error Unauthorized(address caller);
    #|    error InsufficientShares(uint256 available, uint256 required);
    #|
    #|    modifier onlyOwner() {
    #|        if (msg.sender != owner) revert Unauthorized(msg.sender);
    #|        _;
    #|    }
    #|
    #|    modifier nonReentrant() {
    #|        if (_reentrancyGuard == 2) revert InsufficientShares(0, 1);
    #|        _reentrancyGuard = 2;
    #|        _;
    #|        _reentrancyGuard = 1;
    #|    }
    #|
    #|    constructor(address initialOwner, uint96 feeBps) payable {
    #|        owner = initialOwner;
    #|        protocolFeeBps = feeBps;
    #|        _reentrancyGuard = 1;
    #|    }
    #|
    #|    function deposit(address receiver, IHook hook) external payable nonReentrant returns (uint256 shares) {
    #|        uint256 amount = msg.value;
    #|        unchecked {
    #|            shares = (amount * (10000 - protocolFeeBps)) / 10000;
    #|            positions[receiver].shares += shares;
    #|            positions[receiver].nonce++;
    #|        }
    #|        try hook.onDeposit{value: 0}(msg.sender, amount) returns (bool ok) {
    #|            if (!ok) revert Unauthorized(msg.sender);
    #|        } catch Error(string memory reason) {
    #|            emit Deposit(msg.sender, receiver, amount, 0);
    #|        } catch (bytes memory lowLevelData) {
    #|            revert InsufficientShares(0, amount);
    #|        }
    #|        emit Deposit(msg.sender, receiver, amount, shares);
    #|    }
    #|
    #|    function packSlotFast(uint128 a, uint128 b) public pure returns (bytes32 packed) {
    #|        assembly ("memory-safe") {
    #|            packed := or(shl(128, a), and(b, 0xffffffffffffffffffffffffffffffff))
    #|            let ptr := mload(0x40)
    #|            mstore(ptr, packed)
    #|            mstore(0x40, add(ptr, 0x20))
    #|        }
    #|    }
    #|
    #|    receive() external payable {}
    #|}
  let amm_router =
    #|pragma solidity ^0.8.24;
    #|
    #|library SafeMathBits {
    #|    function mulDiv(uint256 x, uint256 y, uint256 d) internal pure returns (uint256 z) {
    #|        assembly {
    #|            let prod0 := mul(x, y)
    #|            let mm := mulmod(x, y, not(0))
    #|            let prod1 := sub(sub(mm, prod0), lt(mm, prod0))
    #|            switch iszero(prod1)
    #|            case 1 {
    #|                z := div(prod0, d)
    #|            }
    #|            default {
    #|                if iszero(gt(d, prod1)) {
    #|                    revert(0, 0)
    #|                }
    #|                z := div(prod0, d)
    #|            }
    #|        }
    #|    }
    #|}
    #|
    #|contract PoolRouter {
    #|    using SafeMathBits for uint256;
    #|
    #|    struct Pool {
    #|        uint112 reserve0;
    #|        uint112 reserve1;
    #|        uint32 blockTimestampLast;
    #|    }
    #|
    #|    mapping(bytes32 => Pool) public pools;
    #|    mapping(address => mapping(uint256 => uint256)) public userDeposits;
    #|
    #|    modifier ensure(uint256 deadline) {
    #|        if (block.timestamp > deadline) revert();
    #|        _;
    #|    }
    #|
    #|    function swapExactETH(bytes32 poolId, uint256 minOut, uint256 deadline)
    #|        external
    #|        payable
    #|        ensure(deadline)
    #|        returns (uint256 amountOut)
    #|    {
    #|        uint256 r0 = pools[poolId].reserve0;
    #|        uint256 r1 = pools[poolId].reserve1;
    #|        uint256 amountInWithFee = msg.value * 997;
    #|        amountOut = amountInWithFee.mulDiv(r1, r0 * 1000 + amountInWithFee);
    #|        for (uint256 i = 0; i < 3; i++) {
    #|            userDeposits[msg.sender][i] += amountOut;
    #|        }
    #|        if (amountOut < minOut) revert();
    #|    }
    #|
    #|    function rawCopyCalldata(uint256 offset, uint256 len) external pure returns (bytes32 h) {
    #|        assembly ("memory-safe") {
    #|            let dst := mload(0x40)
    #|            for { let i := 0 } lt(i, len) { i := add(i, 32) } {
    #|                mstore(add(dst, i), calldataload(add(offset, i)))
    #|            }
    #|            h := keccak256(dst, len)
    #|        }
    #|    }
    #|}
  let err_lex =
    #|pragma solidity ^0.8.24;
    #|contract BadHex {
    #|    bytes constant DATA = hex"deadbeefZZ";
    #|}
  let err_parse =
    #|pragma solidity ^0.8.24;
    #|contract BadMap {
    #|    mapping(address -> uint256) balances;
    #|}
  let err_sem_pure_sstore =
    #|pragma solidity ^0.8.24;
    #|contract BadPure {
    #|    function cheat() external pure {
    #|        assembly {
    #|            sstore(0, 1)
    #|        }
    #|    }
    #|}
  let err_sem_unknown_mod =
    #|pragma solidity ^0.8.24;
    #|contract BadMod {
    #|    function run() external payable onlyAdmin {}
    #|}
  [
    { src: vault_contract, expect_err: 0 },
    { src: amm_router, expect_err: 0 },
    { src: err_lex, expect_err: 1 },
    { src: err_parse, expect_err: 2 },
    { src: err_sem_pure_sstore, expect_err: 3 },
    { src: err_sem_unknown_mod, expect_err: 3 },
  ]
}
