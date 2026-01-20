// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IContinuousClearingAuctionFactory} from "../src/interfaces/IContinuousClearingAuctionFactory.sol";
import {ContinuousClearingAuctionFactory} from "../src/ContinuousClearingAuctionFactory.sol";
import {IDistributionContract} from "../src/interfaces/external/IDistributionContract.sol";
import {AuctionParameters} from "../src/interfaces/IContinuousClearingAuction.sol";

/**
 * @title TestAuctionToken
 * @notice Simple ERC20 token for testing auction deployment
 */
contract TestAuctionToken is ERC20 {
    constructor(string memory name, string memory symbol, uint256 totalSupply) ERC20(name, symbol) {
        _mint(msg.sender, totalSupply);
    }
}

/**
 * @title DeploySepolia
 * @notice Deployment script for Sepolia testnet
 * @dev Run with: forge script script/DeploySepolia.s.sol --rpc-url $SEPOLIA_RPC_URL --broadcast --verify
 */
contract DeploySepolia is Script {
    // Configuration constants
    uint256 constant TOTAL_TOKEN_SUPPLY = 250_000_000e18; // 250M tokens with 18 decimals
    uint256 constant AUCTION_PERCENTAGE = 70; // 70% of supply
    uint256 constant AUCTION_SUPPLY = (TOTAL_TOKEN_SUPPLY * AUCTION_PERCENTAGE) / 100; // 175M tokens

    // Sepolia block parameters
    uint256 constant BLOCKS_PER_DAY = 7200; // ~12 second block time
    // Using 50,000 blocks for even distribution (10,000,000 / 200 = 50,000)
    // This is approximately 6.94 days
    uint256 constant AUCTION_DURATION_BLOCKS = 50_000;

    // Q96 format: value * 2^96
    uint256 constant Q96 = 79228162514264337593543950336;

    // Price parameters (in Q96 format)
    uint256 constant FLOOR_PRICE_ETH = 0.001 ether; // 0.001 ETH
    uint256 constant TICK_SPACING_ETH = 0.0005 ether; // 0.0005 ETH
    uint256 constant FLOOR_PRICE_Q96 = 79228162514264339242811392; // 0.001 * Q96
    uint256 constant TICK_SPACING_Q96 = 39614081257132169621405696; // 0.0005 * Q96

    // Graduation threshold - reduced to 10 ETH for testing
    uint128 constant REQUIRED_CURRENCY_RAISED = 10 ether;

    // Auction steps for linear distribution
    // 200 mps × 50,000 blocks = 10,000,000 (exactly 100%)
    uint24 constant LINEAR_MPS = 200;

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console2.log("=================================================");
        console2.log("Deploying to Sepolia");
        console2.log("=================================================");
        console2.log("Deployer:", deployer);
        console2.log("Deployer balance:", deployer.balance / 1e18, "ETH");
        console2.log("");

        vm.startBroadcast(deployerPrivateKey);

        // Step 1: Deploy Test Token
        console2.log("Step 1: Deploying Test Toucan Token...");
        TestAuctionToken token = new TestAuctionToken(
            "Test Toucan Token",
            "TTT",
            TOTAL_TOKEN_SUPPLY
        );
        console2.log("  Token deployed at:", address(token));
        console2.log("  Total supply:", TOTAL_TOKEN_SUPPLY / 1e18, "tokens");
        console2.log("  Auction supply (70%):", AUCTION_SUPPLY / 1e18, "tokens");
        console2.log("");

        // Step 2: Deploy ContinuousClearingAuctionFactory
        console2.log("Step 2: Deploying ContinuousClearingAuctionFactory...");
        ContinuousClearingAuctionFactory factory = new ContinuousClearingAuctionFactory();
        console2.log("  Factory deployed at:", address(factory));
        console2.log("");

        // Step 3: Prepare Auction Parameters
        console2.log("Step 3: Preparing Auction Parameters...");

        // Read configuration from environment or use defaults
        address tokensRecipient = vm.envOr("TOKENS_RECIPIENT", address(0x23f989AE5121c3cCD72416Ca66386Bb06Ba2f50A));
        uint64 startBlock = uint64(vm.envOr("START_BLOCK", uint256(23721890)));

        uint64 endBlock = startBlock + uint64(AUCTION_DURATION_BLOCKS);
        uint64 claimBlock = endBlock + 500; // 500 block buffer after auction ends

        console2.log("  Currency: ETH (address(0))");
        console2.log("  Tokens Recipient:", tokensRecipient);
        console2.log("  Funds Recipient: msg.sender (address(1))");
        console2.log("  Start Block:", startBlock);
        console2.log("  End Block:", endBlock);
        console2.log("    Duration:", AUCTION_DURATION_BLOCKS, "blocks");
        console2.log("  Claim Block:", claimBlock);
        console2.log("  Required Currency Raised:", REQUIRED_CURRENCY_RAISED / 1e18, "ETH");
        console2.log("  Floor Price:", FLOOR_PRICE_ETH / 1e15, "finney");
        console2.log("  Tick Spacing:", TICK_SPACING_ETH / 1e15, "finney");
        console2.log("  Validation Hook: none (address(0))");
        console2.log("");

        // Build auction steps data for linear distribution
        bytes memory auctionStepsData = abi.encodePacked(
            LINEAR_MPS,                          // 200 per block
            uint40(AUCTION_DURATION_BLOCKS)      // for 50,000 blocks
        );

        console2.log("  Auction Steps: Linear distribution");
        console2.log("    - MPS (per block):", LINEAR_MPS);
        console2.log("    - Duration:", AUCTION_DURATION_BLOCKS, "blocks");
        console2.log("    - Steps Data (hex):", vm.toString(auctionStepsData));
        console2.log("");

        AuctionParameters memory params = AuctionParameters({
            currency: address(0),                    // ETH
            tokensRecipient: tokensRecipient,
            fundsRecipient: address(1),              // msg.sender placeholder
            startBlock: startBlock,
            endBlock: endBlock,
            claimBlock: claimBlock,
            requiredCurrencyRaised: REQUIRED_CURRENCY_RAISED,
            tickSpacing: TICK_SPACING_Q96,
            validationHook: address(0),
            floorPrice: FLOOR_PRICE_Q96,
            auctionStepsData: auctionStepsData
        });

        // Step 4: Create Auction via Factory
        console2.log("Step 4: Creating Auction via Factory...");
        bytes memory configData = abi.encode(params);

        IDistributionContract auction = factory.initializeDistribution(
            address(token),
            AUCTION_SUPPLY,
            configData,
            bytes32(0) // No salt (random address)
        );

        console2.log("  Auction created at:", address(auction));
        console2.log("");

        // Step 5: Transfer tokens to auction
        console2.log("Step 5: Funding Auction with tokens...");
        token.transfer(address(auction), AUCTION_SUPPLY);
        console2.log("  Transferred", AUCTION_SUPPLY / 1e18, "tokens to auction");
        console2.log("");

        // Step 6: Activate auction
        console2.log("Step 6: Activating Auction...");
        auction.onTokensReceived();
        console2.log("  Auction activated successfully!");
        console2.log("");

        vm.stopBroadcast();

        // Print deployment summary
        console2.log("=================================================");
        console2.log("DEPLOYMENT SUMMARY");
        console2.log("=================================================");
        console2.log("Network: Sepolia (chainId 11155111)");
        console2.log("");
        console2.log("Deployed Contracts:");
        console2.log("  Test Token:", address(token));
        console2.log("  Auction Factory:", address(factory));
        console2.log("  Auction:", address(auction));
        console2.log("");
        console2.log("Token Distribution:");
        console2.log("  Total Supply:", TOTAL_TOKEN_SUPPLY / 1e18, "tokens");
        console2.log("  In Auction (70%):", AUCTION_SUPPLY / 1e18, "tokens");
        console2.log("  Remaining (30%):", (TOTAL_TOKEN_SUPPLY - AUCTION_SUPPLY) / 1e18, "tokens");
        console2.log("  Deployer Balance:", token.balanceOf(deployer) / 1e18, "tokens");
        console2.log("");
        console2.log("Auction Configuration:");
        console2.log("  Duration:", AUCTION_DURATION_BLOCKS, "blocks");
        console2.log("  Start Block:", startBlock);
        console2.log("  End Block:", endBlock);
        console2.log("  Claim Block:", claimBlock);
        console2.log("  Floor Price:", FLOOR_PRICE_ETH / 1e15, "finney");
        console2.log("  Min Raise (10%):", REQUIRED_CURRENCY_RAISED / 1e18, "ETH");
        console2.log("");
        console2.log("Next Steps:");
        console2.log("  1. Verify contracts on Etherscan");
        console2.log("  2. Wait for startBlock", startBlock);
        console2.log("  3. Users can submit bids to:", address(auction));
        console2.log("  4. After endBlock", endBlock, "auction finalizes");
        console2.log("  5. Winners claim tokens after block", claimBlock);
        console2.log("=================================================");
    }
}
