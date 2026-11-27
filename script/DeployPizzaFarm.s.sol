
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import "forge-std/Script.sol";
import "../src/PizzaFarm.sol";

contract DeployPizzaFarm is Script {

    function run() external returns (PizzaFarm farm) {

        require(block.chainid == 1, "Not Ethereum mainnet");

        address pizza = address(bytes20(
            hex"831a3962e31037cf4eb8847cb7ea05aac1db35b6"
        ));

        address slices = address(bytes20(
            hex"a10fc874aa417f898cebcBff3fa548a6e14a083e"
        ));

        address crustOven = address(bytes20(
            hex"1ccdbe4ce02fa837923fd6956abfe0278826e1e6"
        ));

        vm.startBroadcast();

        farm = new PizzaFarm(
            pizza,
            slices,
            crustOven
        );

        vm.stopBroadcast();

        console2.log("PizzaFarm deployed:", address(farm));
    }
}
