// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

interface IPizza {
    function balanceOf(address) external view returns (uint256);
    function transfer(address, uint256) external returns (bool);
    function transferFrom(address, address, uint256) external returns (bool);
}
interface ISlices {
    function ownerOf(uint256) external view returns (address);
    function transferFrom(address, address, uint256) external;
    function sliceLevel(uint256) external view returns (uint8);
}
interface ICrust {
    function crustLevel(uint256) external view returns (uint8);
    function pizza() external view returns (address);
    function pizzaSlices() external view returns (address);
}

/// @notice Permissionless, non-upgradeable NFT staking with declining reward reserve.
/// @dev Standard non-rebasing ERC20 required. No administrator or rescue authority.
contract PizzaFarm {
    uint256 public constant SCALE = 1e27;
    // floor(0.99 ** (1 / 86400) * SCALE).
    uint256 public constant SECOND_RETENTION = 999999883676675127810317475;
    // Conservative arithmetic bound: reward amounts are in raw token units.
    uint256 public constant MAX_ACCOUNTED = 1e45;
    IPizza public immutable pizza;
    ISlices public immutable slices;
    ICrust public immutable crustOven;
    uint256 public reserve;
    uint256 public accountedBalance;
    uint256 public totalStakedWeight;
    uint256 public accRewardPerWeight;
    uint256 public lastUpdate;
    uint256 private unlocked = 1;

    struct Position { address staker; uint8 weight; }
    struct Account { uint256 weight; uint256 paidIndex; uint256 credit; uint256 fraction; }
    mapping(uint256 => Position) public positions;
    mapping(address => Account) public accounts;
    event Funded(address indexed funder, uint256 amount);
    event Synced(uint256 amount);
    event Staked(address indexed user, uint256 indexed tokenId, uint256 weight);
    event Unstaked(address indexed user, uint256 indexed tokenId);
    event Claimed(address indexed user, uint256 amount);
    error Invalid();
    error TransferFailed();
    error Reentrant();
    modifier nonReentrant() {
        if (unlocked != 1) revert Reentrant();
        unlocked = 2; _; unlocked = 1;
    }
    constructor(address p, address s, address c) {
        if (p.code.length == 0 || s.code.length == 0 || c.code.length == 0) revert Invalid();
        pizza = IPizza(p); slices = ISlices(s); crustOven = ICrust(c);
        if (crustOven.pizza() != p || crustOven.pizzaSlices() != s) revert Invalid();
        lastUpdate = block.timestamp;
    }
    function getWeight(uint256 id) public view returns (uint256) {
        slices.ownerOf(id); // reject nonexistent IDs
        uint256 l = slices.sliceLevel(id);
        uint256 c = crustOven.crustLevel(id);
        if (l > 8 || c > 8) revert Invalid();
        return (l + 1) * (c + 1);
    }
    function retention(uint256 secondsElapsed) public pure returns (uint256 r) {
        r = SCALE;
        uint256 b = SECOND_RETENTION;
        while (secondsElapsed != 0) {
            if ((secondsElapsed & 1) != 0) r = r * b / SCALE;
            secondsElapsed >>= 1;
            if (secondsElapsed != 0) b = b * b / SCALE;
        }
    }
    function _emission() internal view returns (uint256) {
        if (totalStakedWeight == 0 || reserve == 0 || block.timestamp == lastUpdate) return 0;
        // Round emission down, not up. Bound keeps multiplication safe.
        return reserve * (SCALE - retention(block.timestamp - lastUpdate)) / SCALE;
    }
    function _checkpoint() internal {
        uint256 emitted = _emission();
        if (emitted != 0) {
            reserve -= emitted;
            accRewardPerWeight += emitted * SCALE / totalStakedWeight;
        }
        lastUpdate = block.timestamp;
    }
    function _sync() internal {
        uint256 balance = pizza.balanceOf(address(this));
        if (balance < accountedBalance) revert Invalid();
        uint256 extra = balance - accountedBalance;
        if (extra != 0) {
            if (balance > MAX_ACCOUNTED) revert Invalid();
            accountedBalance = balance;
            reserve += extra;
            emit Synced(extra);
        }
    }
    function _update() internal { _checkpoint(); _sync(); }
    function _settle(address user) internal {
        Account storage a = accounts[user];
        uint256 scaled = a.weight * (accRewardPerWeight - a.paidIndex) + a.fraction;
        a.credit += scaled / SCALE;
        a.fraction = scaled % SCALE;
        a.paidIndex = accRewardPerWeight;
    }
    function pendingRewards(address user) external view returns (uint256) {
        Account storage a = accounts[user];
        uint256 index = accRewardPerWeight;
        if (totalStakedWeight != 0) index += _emission() * SCALE / totalStakedWeight;
        return a.credit + (a.weight * (index - a.paidIndex) + a.fraction) / SCALE;
    }
    function syncRewards() external nonReentrant { _update(); }
    function fundRewards(uint256 amount) external nonReentrant {
        if (amount == 0) revert Invalid();
        _update();
        uint256 beforeBalance = pizza.balanceOf(address(this));
        _safeCall(abi.encodeCall(IPizza.transferFrom, (msg.sender, address(this), amount)));
        if (pizza.balanceOf(address(this)) - beforeBalance != amount) revert TransferFailed();
        _sync();
        emit Funded(msg.sender, amount);
    }
    function stake(uint256 id) external nonReentrant {
        _update(); _settle(msg.sender); _stake(id);
    }
    function stakeBatch(uint256[] calldata ids) external nonReentrant {
        if (ids.length == 0) revert Invalid();
        _update(); _settle(msg.sender);
        for (uint256 i; i < ids.length; ++i) _stake(ids[i]);
    }
    function _stake(uint256 id) internal {
        if (positions[id].staker != address(0) || slices.ownerOf(id) != msg.sender) revert Invalid();
        uint256 w = getWeight(id);
        positions[id] = Position(msg.sender, uint8(w));
        accounts[msg.sender].weight += w;
        totalStakedWeight += w;
        slices.transferFrom(msg.sender, address(this), id);
        if (slices.ownerOf(id) != address(this)) revert Invalid();
        emit Staked(msg.sender, id, w);
    }
    function unstake(uint256 id) external nonReentrant {
        _update(); _settle(msg.sender); _unstake(id);
    }
    function unstakeBatch(uint256[] calldata ids) external nonReentrant {
        if (ids.length == 0) revert Invalid();
        _update(); _settle(msg.sender);
        for (uint256 i; i < ids.length; ++i) _unstake(ids[i]);
    }
    function _unstake(uint256 id) internal {
        Position memory p = positions[id];
        if (p.staker != msg.sender) revert Invalid();
        delete positions[id];
        accounts[msg.sender].weight -= p.weight;
        totalStakedWeight -= p.weight;
        slices.transferFrom(address(this), msg.sender, id);
        emit Unstaked(msg.sender, id);
    }
    function claimRewards() external nonReentrant returns (uint256 amount) {
        _update(); _settle(msg.sender);
        Account storage a = accounts[msg.sender];
        amount = a.credit;
        if (amount == 0) return 0;
        a.credit = 0;
        accountedBalance -= amount;
        _safeCall(abi.encodeCall(IPizza.transfer, (msg.sender, amount)));
        if (pizza.balanceOf(address(this)) != accountedBalance) revert TransferFailed();
        emit Claimed(msg.sender, amount);
    }
    function _safeCall(bytes memory data) internal {
        (bool ok, bytes memory result) = address(pizza).call(data);
        if (!ok || (result.length != 0 && !abi.decode(result, (bool)))) revert TransferFailed();
    }
}
