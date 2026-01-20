// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";
import {IContinuousClearingAuction} from "../src/interfaces/IContinuousClearingAuction.sol";
import {Currency} from "../src/libraries/CurrencyLibrary.sol";

/**
 * @title SubmitBid
 * @notice Submit one or more bids to an existing auction
 * @dev Run with: forge script script/SubmitBid.s.sol:SubmitBid --rpc-url $SEPOLIA_RPC_URL --broadcast
 *
 * Required environment variables:
 * - PRIVATE_KEY: Bidder private key
 * - SEPOLIA_RPC_URL: RPC endpoint
 *
 * Required config file:
 * - bid-config.json: Contains auction address, bid amounts, and tick multiples for prices
 *   Supports both single bid (backward compatible) and multiple bids (arrays)
 */
contract SubmitBid is Script {
    function _submitSingleBid(
        IContinuousClearingAuction auction,
        uint256 bidAmountWei,
        uint256 maxPrice,
        address bidder,
        uint256 index,
        uint256 total
    ) internal {
        console2.log("Submitting bid", index + 1, "of", total);
        console2.log("  Amount:", bidAmountWei / 1e18, "ETH");
        console2.log("  Max Price (Q96):", maxPrice);

        // Submit bid with ETH
        auction.submitBid{value: bidAmountWei}(
            maxPrice,                     // maxPrice in Q96 format = floor + (tick multiple * tick spacing)
            uint128(bidAmountWei),        // amount of currency to bid
            bidder,                        // owner of the bid
            ""                             // no hook data
        );

        console2.log("  Bid submitted successfully!");
        console2.log("");
    }

    function _printAuctionInfo(IContinuousClearingAuction auction, uint256 floorPrice, uint256 tickSpacing) internal view {
        console2.log("Auction Info:");
        console2.log("  Token:", address(auction.token()));
        console2.log("  Currency:", Currency.unwrap(auction.currency()));
        console2.log("  Start Block:", auction.startBlock());
        console2.log("  End Block:", auction.endBlock());
        console2.log("  Current Block:", block.number);
        console2.log("  Floor Price (Q96):", floorPrice);
        console2.log("  Tick Spacing (Q96):", tickSpacing);
        console2.log("");
    }

    function _printSummary(
        address bidder,
        uint256[] memory bidAmountsWei,
        uint256[] memory tickMultiples,
        uint256 totalAmountWei,
        IContinuousClearingAuction auction
    ) internal view {
        console2.log("=================================================");
        console2.log("BID SUMMARY");
        console2.log("=================================================");
        console2.log("All transactions successful!");
        console2.log("Bidder:", bidder);
        console2.log("Number of bids submitted:", bidAmountsWei.length);
        console2.log("Total amount bid:", totalAmountWei / 1e18, "ETH");
        console2.log("");
        console2.log("Bid Details:");
        for (uint256 i = 0; i < bidAmountsWei.length; i++) {
            console2.log("  Bid", i + 1);
            console2.log("    Amount:", bidAmountsWei[i] / 1e18, "ETH");
            console2.log("    Tick Multiple:", tickMultiples[i]);
        }
        console2.log("");
        console2.log("Next Steps:");
        console2.log("  1. Wait for auction to end at block", auction.endBlock());
        console2.log("  2. Check if your bids won");
        console2.log("  3. Claim tokens after block", auction.claimBlock());
        console2.log("=================================================");
    }

    function run() external {
        uint256 bidderPrivateKey = vm.envUint("PRIVATE_KEY");

        // Read and parse config
        string memory json = vm.readFile(string.concat(vm.projectRoot(), "/bid-config.json"));
        IContinuousClearingAuction auction = IContinuousClearingAuction(vm.parseJsonAddress(json, ".auction.address"));

        // Parse bid parameters
        uint256[] memory bidAmountsWei;
        uint256[] memory tickMultiples;

        // Try parsing arrays (strings need to be parsed as string[] then converted)
        try vm.parseJson(json, ".bid.amountsWei") returns (bytes memory) {
            // Parse amountsWei as string array first, then convert each to uint256
            string[] memory amountStrings = abi.decode(vm.parseJson(json, ".bid.amountsWei"), (string[]));
            tickMultiples = abi.decode(vm.parseJson(json, ".bid.tickMultiples"), (uint256[]));

            require(amountStrings.length == tickMultiples.length, "Arrays must have same length");
            require(amountStrings.length > 0, "Arrays cannot be empty");

            bidAmountsWei = new uint256[](amountStrings.length);
            for (uint256 i = 0; i < amountStrings.length; i++) {
                bidAmountsWei[i] = vm.parseUint(amountStrings[i]);
                console2.log("Parsed amount", i, ":", bidAmountsWei[i]);
            }
        } catch {
            // Single bid format (backward compatible)
            bidAmountsWei = new uint256[](1);
            tickMultiples = new uint256[](1);
            bidAmountsWei[0] = vm.parseJsonUint(json, ".bid.amountWei");
            tickMultiples[0] = vm.parseJsonUint(json, ".bid.tickMultiple");
        }

        // Print header
        address bidder = vm.addr(bidderPrivateKey);
        console2.log("=================================================");
        console2.log("Submitting Bid(s) to Auction");
        console2.log("=================================================");
        console2.log("Bidder:", bidder);
        console2.log("Bidder balance:", bidder.balance / 1e18, "ETH");
        console2.log("Auction:", address(auction));
        console2.log("");

        uint256 tickSpacing = auction.tickSpacing();
        uint256 floorPrice = auction.floorPrice();
        _printAuctionInfo(auction, floorPrice, tickSpacing);

        // Calculate and validate total
        uint256 totalAmountWei = 0;
        for (uint256 i = 0; i < bidAmountsWei.length; i++) {
            totalAmountWei += bidAmountsWei[i];
        }

        console2.log("Number of bids to submit:", bidAmountsWei.length);
        console2.log("Total amount needed:", totalAmountWei / 1e18, "ETH");
        console2.log("");

        require(block.number >= auction.startBlock(), "Auction has not started yet");
        require(block.number < auction.endBlock(), "Auction has ended");
        require(bidder.balance >= totalAmountWei, "Insufficient balance");

        // Submit bids
        vm.startBroadcast(bidderPrivateKey);
        for (uint256 i = 0; i < bidAmountsWei.length; i++) {
            uint256 maxPrice = floorPrice + (tickMultiples[i] * tickSpacing);
            _submitSingleBid(auction, bidAmountsWei[i], maxPrice, bidder, i, bidAmountsWei.length);
        }
        vm.stopBroadcast();

        _printSummary(bidder, bidAmountsWei, tickMultiples, totalAmountWei, auction);
    }
}
