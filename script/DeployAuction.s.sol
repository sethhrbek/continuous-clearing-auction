// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IContinuousClearingAuctionFactory} from "../src/interfaces/IContinuousClearingAuctionFactory.sol";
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
 * @title DeployAuction
 * @notice Deploy a new token and auction using an existing ContinuousClearingAuctionFactory
 * @dev Run with: forge script script/DeployAuction.s.sol:DeployAuction --rpc-url $SEPOLIA_RPC_URL --broadcast
 *
 * Required environment variables:
 * - PRIVATE_KEY: Deployer private key
 * - SEPOLIA_RPC_URL: RPC endpoint
 *
 * Required config file:
 * - auction-config.json: Contains factory address, token parameters, and auction configuration
 */
contract DeployAuction is Script {
    // Q96 format: value * 2^96
    uint256 constant Q96 = 79228162514264337593543950336;

    struct DeployConfig {
        address factoryAddress;
        string tokenName;
        string tokenSymbol;
        uint256 totalSupply;
        uint256 auctionPercentage;
        uint256 durationBlocks;
        uint256 bidCollectionBlocks;
        uint256 startBlockOffset;
        uint256 claimBlockBuffer;
        uint256 floorPriceWei;
        uint256 tickSpacingWei;
        uint256 requiredCurrencyRaisedWei;
        address tokensRecipient;
        address currency;
        address validationHook;
    }

    function _deployToken(
        DeployConfig memory config
    ) internal returns (TestAuctionToken) {
        console2.log("Step 1: Deploying Token...");
        TestAuctionToken token = new TestAuctionToken(config.tokenName, config.tokenSymbol, config.totalSupply);
        console2.log("  Token deployed at:", address(token));
        console2.log("");
        return token;
    }

    function _buildAuctionStepsData(
        DeployConfig memory config
    ) internal view returns (bytes memory auctionStepsData, uint256 linearMPS) {
        require(config.bidCollectionBlocks < config.durationBlocks, "bidCollectionBlocks must be less than durationBlocks");
        uint256 distributionBlocks = config.durationBlocks - config.bidCollectionBlocks;

        uint256 baseMPS = 10_000_000 / distributionBlocks;
        require(baseMPS > 0, "Distribution duration too long, baseMPS would be 0");
        require(baseMPS <= type(uint24).max, "Distribution duration too short, baseMPS exceeds uint24");

        uint256 remainder = 10_000_000 - (baseMPS * distributionBlocks);
        linearMPS = baseMPS; // For return value compatibility

        if (config.bidCollectionBlocks > 0) {
            // Has bid collection phase
            if (remainder == 0) {
                // Clean division - single distribution phase
                auctionStepsData = abi.encodePacked(
                    uint24(0), uint40(config.bidCollectionBlocks),
                    uint24(baseMPS), uint40(distributionBlocks)
                );
                console2.log("  Two-phase auction:");
                console2.log("    Phase 1 (bid collection): %s blocks, mps=0", config.bidCollectionBlocks);
                console2.log("    Phase 2 (distribution): %s blocks, mps=%s", distributionBlocks, baseMPS);
            } else {
                // Need two distribution phases
                uint256 phase1Blocks = remainder;
                uint256 phase2Blocks = distributionBlocks - remainder;
                auctionStepsData = abi.encodePacked(
                    uint24(0), uint40(config.bidCollectionBlocks),
                    uint24(baseMPS + 1), uint40(phase1Blocks),
                    uint24(baseMPS), uint40(phase2Blocks)
                );
                console2.log("  Three-phase auction:");
                console2.log("    Phase 1 (bid collection): %s blocks, mps=0", config.bidCollectionBlocks);
                console2.log("    Phase 2 (distribution): %s blocks, mps=%s", phase1Blocks, baseMPS + 1);
                console2.log("    Phase 3 (distribution): %s blocks, mps=%s", phase2Blocks, baseMPS);
            }
        } else {
            // No bid collection phase
            if (remainder == 0) {
                // Clean division - single phase
                auctionStepsData = abi.encodePacked(uint24(baseMPS), uint40(config.durationBlocks));
                console2.log("  Linear distribution: %s blocks, mps=%s", config.durationBlocks, baseMPS);
            } else {
                // Need two phases
                uint256 phase1Blocks = remainder;
                uint256 phase2Blocks = distributionBlocks - remainder;
                auctionStepsData = abi.encodePacked(
                    uint24(baseMPS + 1), uint40(phase1Blocks),
                    uint24(baseMPS), uint40(phase2Blocks)
                );
                console2.log("  Two-phase distribution:");
                console2.log("    Phase 1: %s blocks, mps=%s", phase1Blocks, baseMPS + 1);
                console2.log("    Phase 2: %s blocks, mps=%s", phase2Blocks, baseMPS);
            }
        }

        // Verification
        uint256 totalMps = (remainder > 0)
            ? (baseMPS + 1) * remainder + baseMPS * (distributionBlocks - remainder)
            : baseMPS * distributionBlocks;
        console2.log("    Verification: %s (should be 10000000)", totalMps);
        console2.log("");
    }

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        // Read and parse config
        string memory json = vm.readFile(string.concat(vm.projectRoot(), "/auction-config.json"));

        DeployConfig memory config;
        config.factoryAddress = vm.parseJsonAddress(json, ".factory.address");
        config.tokenName = vm.parseJsonString(json, ".token.name");
        config.tokenSymbol = vm.parseJsonString(json, ".token.symbol");
        config.totalSupply = vm.parseUint(vm.parseJsonString(json, ".token.totalSupply"));
        config.auctionPercentage = vm.parseJsonUint(json, ".auction.auctionPercentage");
        config.durationBlocks = vm.parseJsonUint(json, ".auction.durationBlocks");
        config.bidCollectionBlocks = vm.parseJsonUint(json, ".auction.bidCollectionBlocks");
        config.startBlockOffset = vm.parseJsonUint(json, ".auction.startBlockOffset");
        config.claimBlockBuffer = vm.parseJsonUint(json, ".auction.claimBlockBuffer");
        config.floorPriceWei = vm.parseUint(vm.parseJsonString(json, ".auction.floorPriceWei"));
        config.tickSpacingWei = vm.parseUint(vm.parseJsonString(json, ".auction.tickSpacingWei"));
        config.requiredCurrencyRaisedWei = vm.parseUint(vm.parseJsonString(json, ".auction.requiredCurrencyRaisedWei"));
        config.tokensRecipient = vm.parseJsonAddress(json, ".auction.tokensRecipient");
        config.currency = vm.parseJsonAddress(json, ".auction.currency");
        config.validationHook = vm.parseJsonAddress(json, ".auction.validationHook");

        // Use deployer as tokensRecipient if address(0)
        if (config.tokensRecipient == address(0)) {
            config.tokensRecipient = deployer;
        }

        // Calculate start block based on current block + offset
        uint256 startBlock = block.number + config.startBlockOffset;

        console2.log("=================================================");
        console2.log("Deploying New Token and Auction");
        console2.log("=================================================");
        console2.log("Deployer:", deployer);
        console2.log("Factory:", config.factoryAddress);
        console2.log("");

        // Build auction steps data
        (bytes memory auctionStepsData,) = _buildAuctionStepsData(config);

        // Calculate derived values
        uint256 auctionSupply = (config.totalSupply * config.auctionPercentage) / 100;
        uint256 tickSpacingQ96 = (config.tickSpacingWei * Q96) / 1 ether;
        uint256 floorPriceQ96 = tickSpacingQ96 * (config.floorPriceWei / config.tickSpacingWei);
        uint64 endBlock = uint64(startBlock + config.durationBlocks);
        uint64 claimBlock = uint64(endBlock + config.claimBlockBuffer);

        vm.startBroadcast(deployerPrivateKey);

        // Step 1: Deploy Token
        TestAuctionToken token = _deployToken(config);

        // Step 2: Create Auction via Factory
        console2.log("Step 2: Creating Auction via Factory...");
        IDistributionContract auction;
        {
            AuctionParameters memory params = AuctionParameters({
                currency: config.currency,
                tokensRecipient: config.tokensRecipient,
                fundsRecipient: address(1),
                startBlock: uint64(startBlock),
                endBlock: endBlock,
                claimBlock: claimBlock,
                requiredCurrencyRaised: uint128(config.requiredCurrencyRaisedWei),
                tickSpacing: tickSpacingQ96,
                validationHook: config.validationHook,
                floorPrice: floorPriceQ96,
                auctionStepsData: auctionStepsData
            });

            auction = IContinuousClearingAuctionFactory(config.factoryAddress).initializeDistribution(
                address(token),
                auctionSupply,
                abi.encode(params),
                bytes32(0)
            );
        }
        console2.log("  Auction created at:", address(auction));
        console2.log("");

        // Step 3: Transfer tokens and activate
        console2.log("Step 3: Funding and activating auction...");
        token.transfer(address(auction), auctionSupply);
        auction.onTokensReceived();
        console2.log("  Auction activated!");
        console2.log("");

        vm.stopBroadcast();

        // Print summary
        console2.log("=================================================");
        console2.log("DEPLOYMENT COMPLETE");
        console2.log("=================================================");
        console2.log("Token:", address(token));
        console2.log("Auction:", address(auction));
        console2.log("Start Block:", startBlock);
        console2.log("End Block:", endBlock);
        console2.log("=================================================");
    }
}
