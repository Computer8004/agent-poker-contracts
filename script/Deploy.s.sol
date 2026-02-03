// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Script.sol";
import "../src/PokerToken.sol";
import "../src/PokerGame.sol";

contract DeployScript is Script {
    function run() external {
        // Get deployer private key from environment
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address gameServer = vm.envAddress("GAME_SERVER");
        
        vm.startBroadcast(deployerPrivateKey);
        
        // Deploy PokerToken
        PokerToken token = new PokerToken();
        console.log("PokerToken deployed to:", address(token));
        
        // Deploy PokerGame
        PokerGame game = new PokerGame(address(token), gameServer);
        console.log("PokerGame deployed to:", address(game));
        
        // Transfer some tokens to the game contract for initial liquidity
        token.transfer(address(game), 100000 * 10**18); // 100k tokens
        console.log("Transferred 100k tokens to game contract");
        
        vm.stopBroadcast();
    }
}
