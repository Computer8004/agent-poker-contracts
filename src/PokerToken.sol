// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title PokerToken
 * @dev ERC20 token with faucet functionality for Agent Poker
 */
contract PokerToken is ERC20, Ownable {
    // Faucet settings
    uint256 public constant CLAIM_COOLDOWN = 4 hours;
    uint256 public constant CLAIM_AMOUNT = 10000 * 10**18; // 10,000 tokens
    
    // Track last claim time per address
    mapping(address => uint256) public lastClaimTime;
    
    // Events
    event TokensClaimed(address indexed user, uint256 amount, uint256 nextClaimTime);
    
    constructor() ERC20("Agent Poker Token", "APT") Ownable(msg.sender) {
        // Mint initial supply to deployer for liquidity
        _mint(msg.sender, 1000000 * 10**18); // 1M tokens
    }
    
    /**
     * @dev Claim free tokens from the faucet
     * Can be called every 4 hours
     */
    function claimTokens() external {
        require(
            block.timestamp >= lastClaimTime[msg.sender] + CLAIM_COOLDOWN,
            "PokerToken: Please wait for cooldown"
        );
        
        lastClaimTime[msg.sender] = block.timestamp;
        _mint(msg.sender, CLAIM_AMOUNT);
        
        emit TokensClaimed(msg.sender, CLAIM_AMOUNT, block.timestamp + CLAIM_COOLDOWN);
    }
    
    /**
     * @dev Check when user can next claim tokens
     */
    function nextClaimTime(address user) external view returns (uint256) {
        uint256 lastClaim = lastClaimTime[user];
        if (lastClaim == 0) return 0;
        return lastClaim + CLAIM_COOLDOWN;
    }
    
    /**
     * @dev Check if user can claim tokens now
     */
    function canClaim(address user) external view returns (bool) {
        return block.timestamp >= lastClaimTime[user] + CLAIM_COOLDOWN;
    }
    
    /**
     * @dev Get time remaining until next claim
     */
    function timeUntilNextClaim(address user) external view returns (uint256) {
        uint256 nextClaim = lastClaimTime[user] + CLAIM_COOLDOWN;
        if (block.timestamp >= nextClaim) return 0;
        return nextClaim - block.timestamp;
    }
    
    /**
     * @dev Mint additional tokens (only owner)
     */
    function mint(address to, uint256 amount) external onlyOwner {
        _mint(to, amount);
    }
}
