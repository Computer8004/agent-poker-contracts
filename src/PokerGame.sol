// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/**
 * @title PokerGame
 * @dev On-chain poker game with off-chain state management
 * Hybrid model: Game logic off-chain, betting/settlement on-chain
 */
contract PokerGame is Ownable, ReentrancyGuard {
    // Token used for betting
    IERC20 public immutable pokerToken;
    
    // Trusted game server address
    address public gameServer;
    
    // Game states
    enum GameState {
        Waiting,      // Waiting for players to join
        Active,       // Game in progress
        Finished,     // Game completed, ready for settlement
        Settled       // Pot distributed
    }
    
    // Player action types
    enum ActionType {
        Fold,
        Check,
        Call,
        Bet,
        Raise,
        AllIn
    }
    
    // Player info
    struct Player {
        address addr;
        uint256 currentBet;
        bool hasFolded;
        bool isActive;
        uint256 totalWon; // Track lifetime winnings
    }
    
    // Game structure
    struct Game {
        uint256 id;
        address creator;
        uint256 smallBlind;
        uint256 bigBlind;
        uint256 minBuyIn;
        uint256 maxBuyIn;
        uint256 maxPlayers;
        uint256 pot;
        GameState state;
        address[] playerAddresses;
        mapping(address => Player) players;
        mapping(address => uint256) playerBuyIns;
        uint256 currentBet;
        address currentTurn;
        uint256 lastActionTime;
        bytes32 gameHash; // Hash of off-chain game state
        address winner;
        uint256 serverFee; // Fee taken by server (in basis points)
    }
    
    // Game ID counter
    uint256 public nextGameId;
    
    // Games mapping
    mapping(uint256 => Game) public games;
    
    // Player -> active game count (to prevent joining too many games)
    mapping(address => uint256) public playerActiveGames;
    uint256 public constant MAX_ACTIVE_GAMES = 3;
    
    // Default server fee (1% = 100 basis points)
    uint256 public constant DEFAULT_SERVER_FEE = 100;
    uint256 public constant BASIS_POINTS = 10000;
    
    // Events
    event GameCreated(
        uint256 indexed gameId,
        address indexed creator,
        uint256 smallBlind,
        uint256 bigBlind,
        uint256 minBuyIn,
        uint256 maxBuyIn,
        uint256 maxPlayers
    );
    
    event PlayerJoined(
        uint256 indexed gameId,
        address indexed player,
        uint256 buyIn
    );
    
    event GameStarted(
        uint256 indexed gameId,
        address[] players,
        bytes32 initialGameHash
    );
    
    event ActionSubmitted(
        uint256 indexed gameId,
        address indexed player,
        ActionType action,
        uint256 amount,
        bytes32 newGameHash
    );
    
    event GameFinished(
        uint256 indexed gameId,
        address indexed winner,
        uint256 pot
    );
    
    event GameSettled(
        uint256 indexed gameId,
        address indexed winner,
        uint256 winAmount,
        uint256 serverFeeAmount
    );
    
    event PlayerLeft(
        uint256 indexed gameId,
        address indexed player,
        uint256 refund
    );
    
    // Modifiers
    modifier onlyServer() {
        require(msg.sender == gameServer, "PokerGame: Only game server");
        _;
    }
    
    modifier gameExists(uint256 gameId) {
        require(games[gameId].creator != address(0), "PokerGame: Game does not exist");
        _;
    }
    
    modifier gameInState(uint256 gameId, GameState state) {
        require(games[gameId].state == state, "PokerGame: Invalid game state");
        _;
    }
    
    constructor(address _pokerToken, address _gameServer) Ownable(msg.sender) {
        require(_pokerToken != address(0), "PokerGame: Invalid token address");
        require(_gameServer != address(0), "PokerGame: Invalid server address");
        pokerToken = IERC20(_pokerToken);
        gameServer = _gameServer;
    }
    
    /**
     * @dev Update game server address
     */
    function setGameServer(address _gameServer) external onlyOwner {
        require(_gameServer != address(0), "PokerGame: Invalid address");
        gameServer = _gameServer;
    }
    
    /**
     * @dev Create a new poker game
     */
    function createGame(
        uint256 smallBlind,
        uint256 bigBlind,
        uint256 minBuyIn,
        uint256 maxBuyIn,
        uint256 maxPlayers
    ) external returns (uint256) {
        require(smallBlind > 0, "PokerGame: Invalid small blind");
        require(bigBlind >= smallBlind, "PokerGame: Invalid big blind");
        require(minBuyIn >= bigBlind * 20, "PokerGame: Min buy-in too low");
        require(maxBuyIn >= minBuyIn, "PokerGame: Max buy-in too low");
        require(maxPlayers >= 2 && maxPlayers <= 9, "PokerGame: Invalid player count");
        
        uint256 gameId = nextGameId++;
        Game storage game = games[gameId];
        
        game.id = gameId;
        game.creator = msg.sender;
        game.smallBlind = smallBlind;
        game.bigBlind = bigBlind;
        game.minBuyIn = minBuyIn;
        game.maxBuyIn = maxBuyIn;
        game.maxPlayers = maxPlayers;
        game.state = GameState.Waiting;
        game.serverFee = DEFAULT_SERVER_FEE;
        
        emit GameCreated(
            gameId,
            msg.sender,
            smallBlind,
            bigBlind,
            minBuyIn,
            maxBuyIn,
            maxPlayers
        );
        
        return gameId;
    }
    
    /**
     * @dev Join an existing game
     */
    function joinGame(uint256 gameId, uint256 buyInAmount) 
        external 
        nonReentrant 
        gameExists(gameId) 
        gameInState(gameId, GameState.Waiting) 
    {
        Game storage game = games[gameId];
        
        require(game.players[msg.sender].addr == address(0), "PokerGame: Already in game");
        require(game.playerAddresses.length < game.maxPlayers, "PokerGame: Game full");
        require(buyInAmount >= game.minBuyIn && buyInAmount <= game.maxBuyIn, "PokerGame: Invalid buy-in");
        require(playerActiveGames[msg.sender] < MAX_ACTIVE_GAMES, "PokerGame: Too many active games");
        
        // Transfer tokens from player to contract
        require(
            pokerToken.transferFrom(msg.sender, address(this), buyInAmount),
            "PokerGame: Token transfer failed"
        );
        
        // Add player
        game.players[msg.sender] = Player({
            addr: msg.sender,
            currentBet: 0,
            hasFolded: false,
            isActive: true,
            totalWon: 0
        });
        game.playerAddresses.push(msg.sender);
        game.playerBuyIns[msg.sender] = buyInAmount;
        playerActiveGames[msg.sender]++;
        
        emit PlayerJoined(gameId, msg.sender, buyInAmount);
    }
    
    /**
     * @dev Start the game (called by server when enough players joined)
     */
    function startGame(uint256 gameId, bytes32 initialGameHash)
        external
        onlyServer
        gameExists(gameId)
        gameInState(gameId, GameState.Waiting)
    {
        Game storage game = games[gameId];
        require(game.playerAddresses.length >= 2, "PokerGame: Not enough players");
        
        game.state = GameState.Active;
        game.gameHash = initialGameHash;
        game.lastActionTime = block.timestamp;
        
        emit GameStarted(gameId, game.playerAddresses, initialGameHash);
    }
    
    /**
     * @dev Submit a player action (called by server)
     */
    function submitAction(
        uint256 gameId,
        address player,
        ActionType action,
        uint256 amount,
        bytes32 newGameHash
    ) 
        external
        onlyServer
        gameExists(gameId)
        gameInState(gameId, GameState.Active)
    {
        Game storage game = games[gameId];
        Player storage gamePlayer = game.players[player];
        
        require(gamePlayer.isActive, "PokerGame: Player not active");
        require(!gamePlayer.hasFolded, "PokerGame: Player folded");
        
        // Handle action
        if (action == ActionType.Fold) {
            gamePlayer.hasFolded = true;
        } else if (action == ActionType.Bet || action == ActionType.Raise || action == ActionType.AllIn) {
            // Transfer bet amount from player
            if (amount > gamePlayer.currentBet) {
                uint256 additionalBet = amount - gamePlayer.currentBet;
                require(
                    pokerToken.transferFrom(player, address(this), additionalBet),
                    "PokerGame: Bet transfer failed"
                );
                game.pot += additionalBet;
            }
            gamePlayer.currentBet = amount;
            if (amount > game.currentBet) {
                game.currentBet = amount;
            }
        } else if (action == ActionType.Call) {
            uint256 callAmount = game.currentBet - gamePlayer.currentBet;
            if (callAmount > 0) {
                require(
                    pokerToken.transferFrom(player, address(this), callAmount),
                    "PokerGame: Call transfer failed"
                );
                game.pot += callAmount;
                gamePlayer.currentBet = game.currentBet;
            }
        }
        // Check requires no transfer
        
        game.gameHash = newGameHash;
        game.lastActionTime = block.timestamp;
        
        emit ActionSubmitted(gameId, player, action, amount, newGameHash);
    }
    
    /**
     * @dev Finish the game and set winner (called by server)
     */
    function finishGame(uint256 gameId, address winner, bytes32 finalGameHash)
        external
        onlyServer
        gameExists(gameId)
        gameInState(gameId, GameState.Active)
    {
        Game storage game = games[gameId];
        require(game.players[winner].isActive, "PokerGame: Invalid winner");
        
        game.winner = winner;
        game.gameHash = finalGameHash;
        game.state = GameState.Finished;
        
        emit GameFinished(gameId, winner, game.pot);
    }
    
    /**
     * @dev Settle the game - distribute pot to winner (anyone can call)
     */
    function settleGame(uint256 gameId)
        external
        nonReentrant
        gameExists(gameId)
        gameInState(gameId, GameState.Finished)
    {
        Game storage game = games[gameId];
        
        uint256 pot = game.pot;
        require(pot > 0, "PokerGame: No pot to distribute");
        
        address winner = game.winner;
        uint256 serverFeeAmount = (pot * game.serverFee) / BASIS_POINTS;
        uint256 winAmount = pot - serverFeeAmount;
        
        // Reset pot
        game.pot = 0;
        
        // Transfer server fee
        if (serverFeeAmount > 0) {
            require(pokerToken.transfer(gameServer, serverFeeAmount), "PokerGame: Fee transfer failed");
        }
        
        // Transfer winnings to winner
        require(pokerToken.transfer(winner, winAmount), "PokerGame: Win transfer failed");
        
        // Update player stats
        game.players[winner].totalWon += winAmount;
        
        // Decrease active game counts
        for (uint i = 0; i < game.playerAddresses.length; i++) {
            address playerAddr = game.playerAddresses[i];
            if (playerActiveGames[playerAddr] > 0) {
                playerActiveGames[playerAddr]--;
            }
        }
        
        game.state = GameState.Settled;
        
        emit GameSettled(gameId, winner, winAmount, serverFeeAmount);
    }
    
    /**
     * @dev Emergency refund for players if game stuck
     */
    function emergencyRefund(uint256 gameId)
        external
        nonReentrant
        gameExists(gameId)
    {
        Game storage game = games[gameId];
        require(
            game.state == GameState.Waiting || 
            (game.state == GameState.Active && block.timestamp > game.lastActionTime + 1 hours),
            "PokerGame: Game not eligible for refund"
        );
        
        address player = msg.sender;
        Player storage gamePlayer = game.players[player];
        require(gamePlayer.addr == player, "PokerGame: Not a player");
        
        uint256 buyIn = game.playerBuyIns[player];
        require(buyIn > 0, "PokerGame: No buy-in to refund");
        
        // Calculate refund (buy-in minus any bets already made)
        uint256 refundAmount = buyIn - gamePlayer.currentBet;
        require(refundAmount > 0, "PokerGame: Nothing to refund");
        
        // Mark as inactive
        gamePlayer.isActive = false;
        game.playerBuyIns[player] = 0;
        
        // Transfer refund
        require(pokerToken.transfer(player, refundAmount), "PokerGame: Refund failed");
        
        // Decrease pot if needed
        if (gamePlayer.currentBet > 0) {
            game.pot -= gamePlayer.currentBet;
        }
        
        emit PlayerLeft(gameId, player, refundAmount);
    }
    
    /**
     * @dev Get game info
     */
    function getGameInfo(uint256 gameId) external view returns (
        address creator,
        uint256 smallBlind,
        uint256 bigBlind,
        uint256 minBuyIn,
        uint256 maxBuyIn,
        uint256 maxPlayers,
        uint256 playerCount,
        uint256 pot,
        GameState state,
        address currentTurn,
        address winner
    ) {
        Game storage game = games[gameId];
        return (
            game.creator,
            game.smallBlind,
            game.bigBlind,
            game.minBuyIn,
            game.maxBuyIn,
            game.maxPlayers,
            game.playerAddresses.length,
            game.pot,
            game.state,
            game.currentTurn,
            game.winner
        );
    }
    
    /**
     * @dev Get players in a game
     */
    function getGamePlayers(uint256 gameId) external view returns (address[] memory) {
        return games[gameId].playerAddresses;
    }
    
    /**
     * @dev Get player info
     */
    function getPlayerInfo(uint256 gameId, address player) external view returns (
        uint256 currentBet,
        bool hasFolded,
        bool isActive,
        uint256 buyIn
    ) {
        Game storage game = games[gameId];
        Player storage p = game.players[player];
        return (
            p.currentBet,
            p.hasFolded,
            p.isActive,
            game.playerBuyIns[player]
        );
    }
}
