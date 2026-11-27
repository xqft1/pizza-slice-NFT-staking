// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;
import '../src/PizzaFarm.sol';

interface Vm {
    function warp(uint256) external;
    function prank(address) external;
    function expectRevert() external;
}
contract MockPizza {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    function mint(address a, uint256 n) external { balanceOf[a] += n; }
    function approve(address a, uint256 n) external returns (bool) { allowance[msg.sender][a] = n; return true; }
    function transfer(address a, uint256 n) external returns (bool) { balanceOf[msg.sender] -= n; balanceOf[a] += n; return true; }
    function transferFrom(address from, address to, uint256 n) external returns (bool) {
        allowance[from][msg.sender] -= n; balanceOf[from] -= n; balanceOf[to] += n; return true;
    }
}
contract MockSlices {
    mapping(uint256 => address) private owners;
    mapping(uint256 => uint8) public sliceLevel;
    mapping(uint256 => address) public approved;
    function mint(address a, uint256 id, uint8 l) external { owners[id] = a; sliceLevel[id] = l; }
    function ownerOf(uint256 id) external view returns (address) { require(owners[id] != address(0)); return owners[id]; }
    function approve(address a, uint256 id) external { require(owners[id] == msg.sender); approved[id] = a; }
    function transferFrom(address from, address to, uint256 id) external {
        require(owners[id] == from && (msg.sender == from || approved[id] == msg.sender));
        owners[id] = to; delete approved[id];
    }
}
contract MockCrust {
    address public pizza;
    address public pizzaSlices;
    mapping(uint256 => uint8) public crustLevel;
    constructor(address p, address s) { pizza = p; pizzaSlices = s; }
    function set(uint256 id, uint8 l) external { crustLevel[id] = l; }
}
contract PizzaFarmTest {
    Vm constant vm = Vm(address(uint160(uint256(keccak256('hevm cheat code')))));
    MockPizza p; MockSlices s; MockCrust c; PizzaFarm f;
    address constant ALICE = address(0xA11CE);
    address constant BOB = address(0xB0B);
    uint256 constant FUND = 100000 ether;
    function setUp() public {
        p = new MockPizza(); s = new MockSlices(); c = new MockCrust(address(p), address(s));
        f = new PizzaFarm(address(p), address(s), address(c));
        p.mint(address(this), FUND * 10); p.approve(address(f), FUND * 10);
        s.mint(ALICE, 1, 0); s.mint(BOB, 2, 8); c.set(2, 8);
        vm.prank(ALICE); s.approve(address(f), 1);
        vm.prank(BOB); s.approve(address(f), 2);
    }
    function near(uint256 a, uint256 b, uint256 tolerance) internal pure {
        require(a >= b ? a - b <= tolerance : b - a <= tolerance, 'not near');
    }
    function testWeightsAndOneDay() public {
        f.fundRewards(FUND);
        vm.prank(ALICE); f.stake(1);
        vm.prank(BOB); f.stake(2);
        require(f.totalStakedWeight() == 82);
        vm.warp(block.timestamp + 1 days);
        uint256 a = f.pendingRewards(ALICE); uint256 b = f.pendingRewards(BOB);
        near(a+b, 1000 ether, 100); near(b, a*81, 100);
        vm.prank(ALICE); f.claimRewards();
        vm.prank(BOB); f.claimRewards();
        near(f.reserve(), 99000 ether, 100);
        require(p.balanceOf(address(f)) == f.accountedBalance());
        require(f.accountedBalance() >= f.reserve());
    }
    function testNoEmissionWhenEmpty() public {
        f.fundRewards(FUND); vm.warp(block.timestamp + 30 days);
        vm.prank(ALICE); f.stake(1);
        require(f.reserve() == FUND && f.pendingRewards(ALICE) == 0);
    }
    function testTopUpNotRetroactive() public {
        f.fundRewards(FUND); vm.prank(ALICE); f.stake(1);
        vm.warp(block.timestamp + 1 days);
        f.fundRewards(FUND);
        near(f.pendingRewards(ALICE), 1000 ether, 100);
        vm.warp(block.timestamp + 1 days);
        near(f.pendingRewards(ALICE), 2990 ether, 100);
    }
    function testDirectFundingStartsAtSync() public {
        vm.prank(ALICE); f.stake(1);
        p.transfer(address(f), FUND);
        vm.warp(block.timestamp + 10 days); f.syncRewards();
        require(f.pendingRewards(ALICE) == 0);
        vm.warp(block.timestamp + 1 days);
        near(f.pendingRewards(ALICE), 1000 ether, 100);
    }
    function testUnstakePreservesRewards() public {
        f.fundRewards(FUND); vm.prank(ALICE); f.stake(1);
        vm.warp(block.timestamp + 1 days); vm.prank(ALICE); f.unstake(1);
        require(s.ownerOf(1) == ALICE && f.totalStakedWeight() == 0);
        uint256 earned = f.pendingRewards(ALICE);
        vm.warp(block.timestamp + 7 days);
        require(f.pendingRewards(ALICE) == earned);
        vm.prank(ALICE); f.claimRewards();
        require(p.balanceOf(ALICE) == earned && f.pendingRewards(ALICE) == 0);
    }
    function testLateStakerCannotEarnPastRewards() public {
        f.fundRewards(FUND); vm.prank(ALICE); f.stake(1);
        vm.warp(block.timestamp + 1 days); vm.prank(BOB); f.stake(2);
        require(f.pendingRewards(BOB) == 0);
        near(f.pendingRewards(ALICE), 1000 ether, 100);
    }
    function testUnauthorizedUnstake() public {
        vm.prank(ALICE); f.stake(1);
        vm.expectRevert(); vm.prank(BOB); f.unstake(1);
        require(s.ownerOf(1) == address(f));
    }
    function testBatch() public {
        s.mint(ALICE, 3, 2); c.set(3, 3);
        vm.prank(ALICE); s.approve(address(f), 3);
        uint256[] memory ids = new uint256[](2); ids[0] = 1; ids[1] = 3;
        vm.prank(ALICE); f.stakeBatch(ids); require(f.totalStakedWeight() == 13);
        vm.prank(ALICE); f.unstakeBatch(ids); require(f.totalStakedWeight() == 0);
        require(s.ownerOf(1) == ALICE && s.ownerOf(3) == ALICE);
    }
    function testFuzzSolvency(uint96 amount, uint32 duration) public {
        uint256 n = uint256(amount) % FUND + 1;
        f.fundRewards(n); vm.prank(ALICE); f.stake(1); vm.prank(BOB); f.stake(2);
        vm.warp(block.timestamp + uint256(duration));
        vm.prank(ALICE); f.claimRewards(); vm.prank(BOB); f.claimRewards();
        require(f.accountedBalance() == p.balanceOf(address(f)));
        require(f.reserve() <= f.accountedBalance());
        require(p.balanceOf(ALICE) + p.balanceOf(BOB) + f.accountedBalance() == n);
    }
}
