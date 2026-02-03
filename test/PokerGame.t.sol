// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/PokerToken.sol";
import "../src/PokerGame.sol";

contract PokerGameTest is Test {
    PokerToken public token;
    PokerGame public game;
    
    address public owner = address(1);
    address public server = address(2);
    address public player1 = address(3);
    address public player2 = address(4);
    address public player3 = address(5);
    
    function setUp() public {
        vm.startPrank(owner);
        token = new PokerToken();
        game = new PokerGame(address(token), server);
        
        // Give tokens to players
        token.transfer(player1, 50000 * 10**18);
        token.transfer(player2, 50000 * 10**18);
        token.transfer(player3, 50000 * 10**18);
        vm.stopPrank();
    }
    
    function testFaucetClaim() public {
        // Test faucet functionality - using owner who has tokens but hasn't claimed
        address testPlayer = address(888);
        
        // Should be able to claim (no previous claim)
        assertTrue(token.canClaim(testPlayer));
        
        // Claim tokens
        vm.prank(testPlayer);
        token.claimTokens();
        
        assertEq(token.balanceOf(testPlayer), 10000 * 10**18);
        assertFalse(token.canClaim(testPlayer));
    }
    
    function testCreateGame() public {
        vm.prank(player1);
        uint256 gameId = game.createGame(
            10 * 10**18,   // small blind
            20 * 10**18,   // big blind
            1000 * 10**18, // min buy-in
            10000 * 10**18, // max buy-in
            6              // max players
        );
        
        assertEq(gameId, 0);
        
        (
            address creator,
            uint256 smallBlind,
            uint256 bigBlind,
            uint256 minBuyIn,
            uint256 maxBuyIn,
            uint256 maxPlayers,
            uint256 playerCount,
            uint256 pot,
            PokerGame.GameState state,
            address currentTurn,
            address winner
        ) = game.getGameInfo(gameId);
        
        assertEq(creator, player1);
        assertEq(smallBlind, 10 * 10**18);
        assertEq(bigBlind, 20 * 10**18);
        assertEq(uint(state), uint(PokerGame.GameState.Waiting));
        assertEq(playerCount, 0);
        assertEq(pot, 0);
    }
    
    function testJoinGame() public {
        // Create game
        vm.prank(player1);
        uint256 gameId = game.createGame(
            10 * 10**18,
            20 * 10**18,
            1000 * 10**18,
            10000 * 10**18,
            6
        );
        
        // Approve and join
        vm.startPrank(player2);
        token.approve(address(game), 5000 * 10**18);
        game.joinGame(gameId, 5000 * 10**18);
        vm.stopPrank();
        
        (
            uint256 currentBet,
            bool hasFolded,
            bool isActive,
            uint256 buyIn
        ) = game.getPlayerInfo(gameId, player2);
        
        assertEq(buyIn, 5000 * 10**18);
        assertTrue(isActive);
        assertFalse(hasFolded);
    }
    
    function testFullGameFlow() public {
        // Create game
        vm.prank(player1);
        uint256 gameId = game.createGame(
            10 * 10**18,
            20 * 10**18,
            1000 * 10**18,
            10000 * 10**18,
            6
        );
        
        // Players join
        vm.startPrank(player1);
        token.approve(address(game), 5000 * 10**18);
        game.joinGame(gameId, 5000 * 10**18);
        vm.stopPrank();
        
        vm.startPrank(player2);
        token.approve(address(game), 5000 * 10**18);
        game.joinGame(gameId, 5000 * 10**18);
        vm.stopPrank();
        
        // Server starts game
        vm.prank(server);
        game.startGame(gameId, bytes32(0));
        
        (, , , , , , , , PokerGame.GameState state, , ) = game.getGameInfo(gameId);
        assertEq(uint256(state), uint256(PokerGame.GameState.Active));
        
        // Server submits some actions
        vm.startPrank(server);
        
        // Player 1 bets
        vm.stopPrank();
        vm.startPrank(player1);
        token.approve(address(game), 100 * 10**18);
        vm.stopPrank();
        
        vm.prank(server);
        game.submitAction(gameId, player1, PokerGame.ActionType.Bet, 100 * 10**18, bytes32(uint256(1)));
        
        // Player 2 calls
        vm.startPrank(player2);
        token.approve(address(game), 100 * 10**18);
        vm.stopPrank();
        
        vm.prank(server);
        game.submitAction(gameId, player2, PokerGame.ActionType.Call, 100 * 10**18, bytes32(uint256(2)));
        
        // Finish game
        vm.prank(server);
        game.finishGame(gameId, player1, bytes32(uint256(3)));
        
        (, , , , , , , , state, , ) = game.getGameInfo(gameId);
        assertEq(uint256(state), uint256(PokerGame.GameState.Finished));
        
        // Settle game
        uint256 potBefore = token.balanceOf(address(game));
        game.settleGame(gameId);
        
        // Check winner got tokens (should be more than initial minus what they bet)
        // Player 1 started with 50k, bet 100, should get back at least their bet plus some winnings
        assertGt(token.balanceOf(player1), 45000 * 10**18);
    }
}
