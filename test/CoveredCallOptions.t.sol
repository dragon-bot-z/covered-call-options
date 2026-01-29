// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test, console2} from "forge-std/Test.sol";
import {CoveredCallOptions} from "../src/CoveredCallOptions.sol";
import {MockERC20} from "../src/MockERC20.sol";

contract CoveredCallOptionsTest is Test {
    CoveredCallOptions public options;
    MockERC20 public weth;  // Underlying
    MockERC20 public usdc;  // Quote token
    
    address alice = makeAddr("alice");  // Writer
    address bob = makeAddr("bob");      // Buyer
    address charlie = makeAddr("charlie");
    
    uint256 constant COLLATERAL = 1 ether;          // 1 WETH
    uint256 constant STRIKE_PRICE = 3500e6;         // $3500 USDC
    uint256 constant PREMIUM = 50e6;                // $50 USDC
    uint256 constant DURATION = 7 days;
    
    function setUp() public {
        // Deploy tokens
        weth = new MockERC20("Wrapped Ether", "WETH", 18);
        usdc = new MockERC20("USD Coin", "USDC", 6);
        
        // Deploy options contract
        options = new CoveredCallOptions(address(weth), address(usdc));
        
        // Fund accounts
        weth.mint(alice, 100 ether);
        weth.mint(bob, 100 ether);
        usdc.mint(alice, 1_000_000e6);
        usdc.mint(bob, 1_000_000e6);
        usdc.mint(charlie, 1_000_000e6);
        
        // Approve
        vm.prank(alice);
        weth.approve(address(options), type(uint256).max);
        vm.prank(alice);
        usdc.approve(address(options), type(uint256).max);
        
        vm.prank(bob);
        weth.approve(address(options), type(uint256).max);
        vm.prank(bob);
        usdc.approve(address(options), type(uint256).max);
        
        vm.prank(charlie);
        usdc.approve(address(options), type(uint256).max);
    }
    
    /*//////////////////////////////////////////////////////////////
                           WRITE OPTION TESTS
    //////////////////////////////////////////////////////////////*/
    
    function test_WriteOption() public {
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, DURATION);
        
        assertEq(optionId, 0);
        
        CoveredCallOptions.Option memory opt = options.getOption(optionId);
        assertEq(opt.writer, alice);
        assertEq(opt.buyer, address(0));
        assertEq(opt.collateralAmount, COLLATERAL);
        assertEq(opt.strikePrice, STRIKE_PRICE);
        assertEq(opt.premium, PREMIUM);
        assertEq(opt.expiry, block.timestamp + DURATION);
        assertEq(uint8(opt.state), uint8(CoveredCallOptions.OptionState.Open));
        
        // Collateral transferred
        assertEq(weth.balanceOf(address(options)), COLLATERAL);
    }
    
    function test_WriteOption_MultipleTimes() public {
        vm.startPrank(alice);
        
        uint256 id1 = options.writeOption(1 ether, STRIKE_PRICE, PREMIUM, DURATION);
        uint256 id2 = options.writeOption(2 ether, 4000e6, 100e6, 14 days);
        uint256 id3 = options.writeOption(0.5 ether, 3000e6, 25e6, 3 days);
        
        vm.stopPrank();
        
        assertEq(id1, 0);
        assertEq(id2, 1);
        assertEq(id3, 2);
        
        assertEq(weth.balanceOf(address(options)), 3.5 ether);
        
        uint256[] memory writerOpts = options.getWriterOptions(alice);
        assertEq(writerOpts.length, 3);
    }
    
    function test_WriteOption_RevertZeroCollateral() public {
        vm.prank(alice);
        vm.expectRevert(CoveredCallOptions.ZeroAmount.selector);
        options.writeOption(0, STRIKE_PRICE, PREMIUM, DURATION);
    }
    
    function test_WriteOption_RevertZeroStrike() public {
        vm.prank(alice);
        vm.expectRevert(CoveredCallOptions.InvalidStrike.selector);
        options.writeOption(COLLATERAL, 0, PREMIUM, DURATION);
    }
    
    function test_WriteOption_RevertZeroDuration() public {
        vm.prank(alice);
        vm.expectRevert(CoveredCallOptions.InvalidExpiry.selector);
        options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, 0);
    }
    
    function test_WriteOption_RevertTooLongDuration() public {
        vm.prank(alice);
        vm.expectRevert(CoveredCallOptions.InvalidExpiry.selector);
        options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, 366 days);
    }
    
    function test_WriteOption_ZeroPremium() public {
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, 0, DURATION);
        
        CoveredCallOptions.Option memory opt = options.getOption(optionId);
        assertEq(opt.premium, 0);
    }
    
    /*//////////////////////////////////////////////////////////////
                         PURCHASE OPTION TESTS
    //////////////////////////////////////////////////////////////*/
    
    function test_PurchaseOption() public {
        // Alice writes
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, DURATION);
        
        uint256 aliceUsdcBefore = usdc.balanceOf(alice);
        uint256 bobUsdcBefore = usdc.balanceOf(bob);
        
        // Bob purchases
        vm.prank(bob);
        options.purchaseOption(optionId);
        
        CoveredCallOptions.Option memory opt = options.getOption(optionId);
        assertEq(opt.buyer, bob);
        assertEq(uint8(opt.state), uint8(CoveredCallOptions.OptionState.Active));
        
        // Premium transferred
        assertEq(usdc.balanceOf(alice), aliceUsdcBefore + PREMIUM);
        assertEq(usdc.balanceOf(bob), bobUsdcBefore - PREMIUM);
        
        uint256[] memory buyerOpts = options.getBuyerOptions(bob);
        assertEq(buyerOpts.length, 1);
        assertEq(buyerOpts[0], optionId);
    }
    
    function test_PurchaseOption_ZeroPremium() public {
        // Alice writes with zero premium
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, 0, DURATION);
        
        // Bob purchases (no payment needed)
        vm.prank(bob);
        options.purchaseOption(optionId);
        
        CoveredCallOptions.Option memory opt = options.getOption(optionId);
        assertEq(opt.buyer, bob);
        assertEq(uint8(opt.state), uint8(CoveredCallOptions.OptionState.Active));
    }
    
    function test_PurchaseOption_RevertNotFound() public {
        vm.prank(bob);
        vm.expectRevert(CoveredCallOptions.OptionNotFound.selector);
        options.purchaseOption(999);
    }
    
    function test_PurchaseOption_RevertAlreadyPurchased() public {
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, DURATION);
        
        vm.prank(bob);
        options.purchaseOption(optionId);
        
        vm.prank(charlie);
        vm.expectRevert(CoveredCallOptions.AlreadyPurchased.selector);
        options.purchaseOption(optionId);
    }
    
    function test_PurchaseOption_RevertExpired() public {
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, DURATION);
        
        // Warp past expiry
        vm.warp(block.timestamp + DURATION + 1);
        
        vm.prank(bob);
        vm.expectRevert(CoveredCallOptions.Expired.selector);
        options.purchaseOption(optionId);
    }
    
    /*//////////////////////////////////////////////////////////////
                          EXERCISE OPTION TESTS
    //////////////////////////////////////////////////////////////*/
    
    function test_ExerciseOption() public {
        // Alice writes
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, DURATION);
        
        // Bob purchases
        vm.prank(bob);
        options.purchaseOption(optionId);
        
        uint256 aliceUsdcBefore = usdc.balanceOf(alice);
        uint256 bobWethBefore = weth.balanceOf(bob);
        uint256 bobUsdcBefore = usdc.balanceOf(bob);
        
        // Warp to expiry
        vm.warp(block.timestamp + DURATION);
        
        // Bob exercises
        vm.prank(bob);
        options.exerciseOption(optionId);
        
        CoveredCallOptions.Option memory opt = options.getOption(optionId);
        assertEq(uint8(opt.state), uint8(CoveredCallOptions.OptionState.Exercised));
        
        // Bob paid strike, received collateral
        assertEq(weth.balanceOf(bob), bobWethBefore + COLLATERAL);
        assertEq(usdc.balanceOf(bob), bobUsdcBefore - STRIKE_PRICE);
        
        // Alice received strike
        assertEq(usdc.balanceOf(alice), aliceUsdcBefore + STRIKE_PRICE);
    }
    
    function test_ExerciseOption_RevertNotBuyer() public {
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, DURATION);
        
        vm.prank(bob);
        options.purchaseOption(optionId);
        
        vm.warp(block.timestamp + DURATION);
        
        vm.prank(charlie);
        vm.expectRevert(CoveredCallOptions.NotBuyer.selector);
        options.exerciseOption(optionId);
    }
    
    function test_ExerciseOption_RevertNotPurchased() public {
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, DURATION);
        
        vm.warp(block.timestamp + DURATION);
        
        vm.prank(bob);
        vm.expectRevert(CoveredCallOptions.NotPurchased.selector);
        options.exerciseOption(optionId);
    }
    
    function test_ExerciseOption_RevertNotExpired() public {
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, DURATION);
        
        vm.prank(bob);
        options.purchaseOption(optionId);
        
        // Try to exercise before expiry
        vm.prank(bob);
        vm.expectRevert(CoveredCallOptions.NotExpired.selector);
        options.exerciseOption(optionId);
    }
    
    function test_ExerciseOption_RevertAlreadySettled() public {
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, DURATION);
        
        vm.prank(bob);
        options.purchaseOption(optionId);
        
        vm.warp(block.timestamp + DURATION);
        
        vm.prank(bob);
        options.exerciseOption(optionId);
        
        // After exercise, state is Exercised, so it fails the Active check
        vm.prank(bob);
        vm.expectRevert(CoveredCallOptions.NotPurchased.selector);
        options.exerciseOption(optionId);
    }
    
    /*//////////////////////////////////////////////////////////////
                           EXPIRE OPTION TESTS
    //////////////////////////////////////////////////////////////*/
    
    function test_ExpireOption_Unpurchased() public {
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, DURATION);
        
        uint256 aliceWethBefore = weth.balanceOf(alice);
        
        vm.warp(block.timestamp + DURATION);
        
        vm.prank(alice);
        options.expireOption(optionId);
        
        CoveredCallOptions.Option memory opt = options.getOption(optionId);
        assertEq(uint8(opt.state), uint8(CoveredCallOptions.OptionState.Expired));
        
        // Collateral returned
        assertEq(weth.balanceOf(alice), aliceWethBefore + COLLATERAL);
    }
    
    function test_ExpireOption_PurchasedNotExercised() public {
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, DURATION);
        
        vm.prank(bob);
        options.purchaseOption(optionId);
        
        uint256 aliceWethBefore = weth.balanceOf(alice);
        
        vm.warp(block.timestamp + DURATION);
        
        // Bob doesn't exercise, Alice reclaims
        vm.prank(alice);
        options.expireOption(optionId);
        
        CoveredCallOptions.Option memory opt = options.getOption(optionId);
        assertEq(uint8(opt.state), uint8(CoveredCallOptions.OptionState.Expired));
        
        // Collateral returned
        assertEq(weth.balanceOf(alice), aliceWethBefore + COLLATERAL);
    }
    
    function test_ExpireOption_RevertNotWriter() public {
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, DURATION);
        
        vm.warp(block.timestamp + DURATION);
        
        vm.prank(bob);
        vm.expectRevert(CoveredCallOptions.NotWriter.selector);
        options.expireOption(optionId);
    }
    
    function test_ExpireOption_RevertNotExpired() public {
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, DURATION);
        
        vm.prank(alice);
        vm.expectRevert(CoveredCallOptions.NotExpired.selector);
        options.expireOption(optionId);
    }
    
    function test_ExpireOption_RevertAlreadyExercised() public {
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, DURATION);
        
        vm.prank(bob);
        options.purchaseOption(optionId);
        
        vm.warp(block.timestamp + DURATION);
        
        vm.prank(bob);
        options.exerciseOption(optionId);
        
        vm.prank(alice);
        vm.expectRevert(CoveredCallOptions.AlreadySettled.selector);
        options.expireOption(optionId);
    }
    
    /*//////////////////////////////////////////////////////////////
                           CANCEL OPTION TESTS
    //////////////////////////////////////////////////////////////*/
    
    function test_CancelOption() public {
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, DURATION);
        
        uint256 aliceWethBefore = weth.balanceOf(alice);
        
        vm.prank(alice);
        options.cancelOption(optionId);
        
        CoveredCallOptions.Option memory opt = options.getOption(optionId);
        assertEq(uint8(opt.state), uint8(CoveredCallOptions.OptionState.Cancelled));
        
        // Collateral returned
        assertEq(weth.balanceOf(alice), aliceWethBefore + COLLATERAL);
    }
    
    function test_CancelOption_RevertNotWriter() public {
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, DURATION);
        
        vm.prank(bob);
        vm.expectRevert(CoveredCallOptions.NotWriter.selector);
        options.cancelOption(optionId);
    }
    
    function test_CancelOption_RevertAlreadyPurchased() public {
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, DURATION);
        
        vm.prank(bob);
        options.purchaseOption(optionId);
        
        vm.prank(alice);
        vm.expectRevert(CoveredCallOptions.AlreadyPurchased.selector);
        options.cancelOption(optionId);
    }
    
    /*//////////////////////////////////////////////////////////////
                           VIEW FUNCTION TESTS
    //////////////////////////////////////////////////////////////*/
    
    function test_IsPurchasable() public {
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, DURATION);
        
        assertTrue(options.isPurchasable(optionId));
        
        // After purchase
        vm.prank(bob);
        options.purchaseOption(optionId);
        
        assertFalse(options.isPurchasable(optionId));
    }
    
    function test_IsPurchasable_Expired() public {
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, DURATION);
        
        vm.warp(block.timestamp + DURATION);
        
        assertFalse(options.isPurchasable(optionId));
    }
    
    function test_IsExercisable() public {
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, DURATION);
        
        assertFalse(options.isExercisable(optionId));
        
        vm.prank(bob);
        options.purchaseOption(optionId);
        
        assertFalse(options.isExercisable(optionId)); // Not expired yet
        
        vm.warp(block.timestamp + DURATION);
        
        assertTrue(options.isExercisable(optionId));
    }
    
    function test_IsReclaimable() public {
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, DURATION);
        
        assertFalse(options.isReclaimable(optionId));
        
        vm.warp(block.timestamp + DURATION);
        
        assertTrue(options.isReclaimable(optionId));
    }
    
    function test_TimeUntilExpiry() public {
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, DURATION);
        
        assertEq(options.timeUntilExpiry(optionId), DURATION);
        
        vm.warp(block.timestamp + 3 days);
        
        assertEq(options.timeUntilExpiry(optionId), 4 days);
        
        vm.warp(block.timestamp + 5 days);
        
        assertEq(options.timeUntilExpiry(optionId), 0);
    }
    
    function test_GetOpenOptionsCount() public {
        assertEq(options.getOpenOptionsCount(), 0);
        
        vm.startPrank(alice);
        options.writeOption(1 ether, STRIKE_PRICE, PREMIUM, DURATION);
        options.writeOption(1 ether, STRIKE_PRICE, PREMIUM, DURATION);
        options.writeOption(1 ether, STRIKE_PRICE, PREMIUM, DURATION);
        vm.stopPrank();
        
        assertEq(options.getOpenOptionsCount(), 3);
        
        // Purchase one
        vm.prank(bob);
        options.purchaseOption(0);
        
        assertEq(options.getOpenOptionsCount(), 2);
    }
    
    function test_WouldProfitAtPrice() public {
        vm.prank(alice);
        uint256 optionId = options.writeOption(COLLATERAL, STRIKE_PRICE, PREMIUM, DURATION);
        
        // At $3000 (below strike) - not profitable
        (bool profitable, uint256 profit) = options.wouldProfitAtPrice(optionId, 3000e6);
        assertFalse(profitable);
        assertEq(profit, 0);
        
        // At $3500 (at strike) - not profitable (break even)
        (profitable, profit) = options.wouldProfitAtPrice(optionId, 3500e6);
        assertFalse(profitable);
        assertEq(profit, 0);
        
        // At $4000 (above strike) - profitable!
        // Value = 1 ETH * $4000 = $4000
        // Cost = $3500
        // Profit = $500
        (profitable, profit) = options.wouldProfitAtPrice(optionId, 4000e6);
        assertTrue(profitable);
        assertEq(profit, 500e6);
    }
    
    /*//////////////////////////////////////////////////////////////
                          FULL SCENARIO TESTS
    //////////////////////////////////////////////////////////////*/
    
    function test_FullScenario_Exercise() public {
        // === Setup ===
        // Alice holds WETH, wants premium income
        // Bob is bullish on ETH, wants upside exposure
        
        // === Alice writes covered call ===
        vm.prank(alice);
        uint256 optionId = options.writeOption(
            1 ether,     // 1 WETH collateral
            3500e6,      // $3500 strike
            50e6,        // $50 premium
            7 days       // 1 week expiry
        );
        
        // Alice's state: -1 WETH locked
        assertEq(weth.balanceOf(address(options)), 1 ether);
        
        // === Bob purchases ===
        uint256 bobUsdcStart = usdc.balanceOf(bob);
        
        vm.prank(bob);
        options.purchaseOption(optionId);
        
        // Bob's state: -$50 premium
        assertEq(usdc.balanceOf(bob), bobUsdcStart - 50e6);
        
        // Alice received premium
        assertEq(usdc.balanceOf(alice), 1_000_000e6 + 50e6);
        
        // === Time passes, ETH moons to $4000 ===
        vm.warp(block.timestamp + 7 days);
        
        // === Bob exercises (profitable!) ===
        // Bob pays $3500, gets 1 WETH worth $4000
        uint256 bobWethStart = weth.balanceOf(bob);
        bobUsdcStart = usdc.balanceOf(bob);
        uint256 aliceUsdcStart = usdc.balanceOf(alice);
        
        vm.prank(bob);
        options.exerciseOption(optionId);
        
        // Bob received 1 WETH
        assertEq(weth.balanceOf(bob), bobWethStart + 1 ether);
        // Bob paid $3500
        assertEq(usdc.balanceOf(bob), bobUsdcStart - 3500e6);
        // Alice received $3500
        assertEq(usdc.balanceOf(alice), aliceUsdcStart + 3500e6);
        
        // === Final accounting ===
        // Alice: Sold 1 WETH for $3500 + $50 premium = $3550 total
        // (Would have been $4000 if she just held - this is the "capped upside" of covered calls)
        // Bob: Bought 1 WETH for $3500 + $50 premium = $3550 total
        // (Market price $4000, so profit = $450)
    }
    
    function test_FullScenario_Expire() public {
        // === Same setup ===
        vm.prank(alice);
        uint256 optionId = options.writeOption(1 ether, 3500e6, 50e6, 7 days);
        
        vm.prank(bob);
        options.purchaseOption(optionId);
        
        // Alice received $50 premium
        assertEq(usdc.balanceOf(alice), 1_000_000e6 + 50e6);
        
        // === Time passes, ETH dumps to $3000 ===
        vm.warp(block.timestamp + 7 days);
        
        // === Bob does NOT exercise (would lose money) ===
        // At $3000 spot, exercising means paying $3500 for something worth $3000
        
        // === Alice reclaims ===
        uint256 aliceWethStart = weth.balanceOf(alice);
        
        vm.prank(alice);
        options.expireOption(optionId);
        
        // Alice gets her WETH back
        assertEq(weth.balanceOf(alice), aliceWethStart + 1 ether);
        
        // === Final accounting ===
        // Alice: Kept 1 WETH + earned $50 premium (great outcome!)
        // Bob: Lost $50 premium (option expired worthless)
    }
    
    /*//////////////////////////////////////////////////////////////
                             FUZZ TESTS
    //////////////////////////////////////////////////////////////*/
    
    function testFuzz_WriteOption(
        uint256 collateral,
        uint256 strike,
        uint256 premium,
        uint256 duration
    ) public {
        collateral = bound(collateral, 1, 50 ether);
        strike = bound(strike, 1, type(uint128).max);
        premium = bound(premium, 0, type(uint128).max);
        duration = bound(duration, 1, 365 days);
        
        weth.mint(alice, collateral);
        
        vm.prank(alice);
        uint256 optionId = options.writeOption(collateral, strike, premium, duration);
        
        CoveredCallOptions.Option memory opt = options.getOption(optionId);
        assertEq(opt.collateralAmount, collateral);
        assertEq(opt.strikePrice, strike);
        assertEq(opt.premium, premium);
    }
    
    function testFuzz_ExercisePreservesTokens(
        uint256 collateral,
        uint256 strike,
        uint256 premium
    ) public {
        collateral = bound(collateral, 1, 50 ether);
        strike = bound(strike, 1, 1_000_000e6);
        premium = bound(premium, 0, 100_000e6);
        
        weth.mint(alice, collateral);
        usdc.mint(bob, strike + premium);
        
        uint256 totalWethBefore = weth.balanceOf(alice) + weth.balanceOf(bob) + weth.balanceOf(address(options));
        uint256 totalUsdcBefore = usdc.balanceOf(alice) + usdc.balanceOf(bob);
        
        vm.prank(alice);
        uint256 optionId = options.writeOption(collateral, strike, premium, DURATION);
        
        vm.prank(bob);
        options.purchaseOption(optionId);
        
        vm.warp(block.timestamp + DURATION);
        
        vm.prank(bob);
        options.exerciseOption(optionId);
        
        uint256 totalWethAfter = weth.balanceOf(alice) + weth.balanceOf(bob) + weth.balanceOf(address(options));
        uint256 totalUsdcAfter = usdc.balanceOf(alice) + usdc.balanceOf(bob);
        
        // Conservation of tokens
        assertEq(totalWethBefore, totalWethAfter);
        assertEq(totalUsdcBefore, totalUsdcAfter);
    }
}
