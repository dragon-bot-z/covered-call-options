// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IERC20} from "forge-std/interfaces/IERC20.sol";

/**
 * @title Covered Call Options
 * @author Dragon Bot Z
 * @notice On-chain covered call options for ERC20 tokens
 * @dev Writers deposit collateral to mint options; buyers can exercise at expiry
 *
 * COVERED CALL MECHANICS:
 * ┌──────────────────────────────────────────────────────────────────┐
 * │                                                                  │
 * │   Writer                         Buyer                           │
 * │     │                              │                             │
 * │  1. │── Deposit 1 ETH ────────────│                             │
 * │     │   + Set strike ($3500)       │                             │
 * │     │   + Set expiry (7 days)      │                             │
 * │     │   + Set premium ($50)        │                             │
 * │     │                              │                             │
 * │  2. │                    Purchase ─│ (pays $50 premium)          │
 * │     │                              │                             │
 * │  3. │         AT EXPIRY:           │                             │
 * │     │                              │                             │
 * │     │   If ETH > $3500:            │                             │
 * │     │     │──────── Exercise ──────│ (pays $3500, gets 1 ETH)   │
 * │     │     (writer gets $3500 + $50)│                             │
 * │     │                              │                             │
 * │     │   If ETH ≤ $3500:            │                             │
 * │     │     │── Reclaim collateral ──│                             │
 * │     │     (writer keeps ETH + $50) │ (option expires worthless) │
 * │     │                              │                             │
 * └──────────────────────────────────────────────────────────────────┘
 */
contract CoveredCallOptions {
    /*//////////////////////////////////////////////////////////////
                                 ERRORS
    //////////////////////////////////////////////////////////////*/
    
    error ZeroAddress();
    error ZeroAmount();
    error InvalidExpiry();
    error InvalidStrike();
    error OptionNotFound();
    error NotWriter();
    error NotBuyer();
    error AlreadyPurchased();
    error NotPurchased();
    error NotExpired();
    error Expired();
    error AlreadySettled();
    error TransferFailed();
    
    /*//////////////////////////////////////////////////////////////
                                 EVENTS
    //////////////////////////////////////////////////////////////*/
    
    event OptionWritten(
        uint256 indexed optionId,
        address indexed writer,
        uint256 collateralAmount,
        uint256 strikePrice,
        uint256 premium,
        uint256 expiry
    );
    
    event OptionPurchased(
        uint256 indexed optionId,
        address indexed buyer
    );
    
    event OptionExercised(
        uint256 indexed optionId,
        address indexed buyer,
        uint256 payout
    );
    
    event OptionExpired(
        uint256 indexed optionId,
        address indexed writer,
        uint256 collateralReturned
    );
    
    event OptionCancelled(
        uint256 indexed optionId,
        address indexed writer
    );
    
    /*//////////////////////////////////////////////////////////////
                                 STRUCTS
    //////////////////////////////////////////////////////////////*/
    
    enum OptionState {
        Open,       // Written, awaiting buyer
        Active,     // Purchased, awaiting expiry
        Exercised,  // Buyer exercised
        Expired,    // Expired without exercise
        Cancelled   // Writer cancelled before purchase
    }
    
    struct Option {
        address writer;          // Who wrote the option
        address buyer;           // Who bought it (0 if none)
        uint256 collateralAmount; // Amount of underlying locked
        uint256 strikePrice;     // Price in quote tokens to exercise
        uint256 premium;         // Cost to purchase option
        uint256 expiry;          // When option expires
        OptionState state;       // Current state
    }
    
    /*//////////////////////////////////////////////////////////////
                                 STATE
    //////////////////////////////////////////////////////////////*/
    
    /// @notice The underlying asset (what's being sold in the call)
    IERC20 public immutable underlyingToken;
    
    /// @notice The quote/settlement token (what buyer pays at exercise)
    IERC20 public immutable quoteToken;
    
    /// @notice Option ID counter
    uint256 public nextOptionId;
    
    /// @notice All options
    mapping(uint256 => Option) public options;
    
    /// @notice Writer's active options
    mapping(address => uint256[]) public writerOptions;
    
    /// @notice Buyer's purchased options
    mapping(address => uint256[]) public buyerOptions;
    
    /*//////////////////////////////////////////////////////////////
                              CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/
    
    /**
     * @notice Create a new covered call market
     * @param _underlyingToken Token that backs the calls (e.g., WETH)
     * @param _quoteToken Token used to pay strike (e.g., USDC)
     */
    constructor(address _underlyingToken, address _quoteToken) {
        if (_underlyingToken == address(0) || _quoteToken == address(0)) {
            revert ZeroAddress();
        }
        underlyingToken = IERC20(_underlyingToken);
        quoteToken = IERC20(_quoteToken);
    }
    
    /*//////////////////////////////////////////////////////////////
                            WRITE OPTION
    //////////////////////////////////////////////////////////////*/
    
    /**
     * @notice Write a covered call option
     * @param collateralAmount Amount of underlying to lock
     * @param strikePrice Price (in quote tokens) buyer pays to exercise
     * @param premium Price (in quote tokens) to purchase the option
     * @param duration How long until expiry (seconds)
     * @return optionId The ID of the created option
     */
    function writeOption(
        uint256 collateralAmount,
        uint256 strikePrice,
        uint256 premium,
        uint256 duration
    ) external returns (uint256 optionId) {
        if (collateralAmount == 0) revert ZeroAmount();
        if (strikePrice == 0) revert InvalidStrike();
        if (duration == 0 || duration > 365 days) revert InvalidExpiry();
        
        // Transfer collateral from writer
        bool success = underlyingToken.transferFrom(msg.sender, address(this), collateralAmount);
        if (!success) revert TransferFailed();
        
        // Create option
        optionId = nextOptionId++;
        uint256 expiry = block.timestamp + duration;
        
        options[optionId] = Option({
            writer: msg.sender,
            buyer: address(0),
            collateralAmount: collateralAmount,
            strikePrice: strikePrice,
            premium: premium,
            expiry: expiry,
            state: OptionState.Open
        });
        
        writerOptions[msg.sender].push(optionId);
        
        emit OptionWritten(
            optionId,
            msg.sender,
            collateralAmount,
            strikePrice,
            premium,
            expiry
        );
    }
    
    /*//////////////////////////////////////////////////////////////
                           PURCHASE OPTION
    //////////////////////////////////////////////////////////////*/
    
    /**
     * @notice Purchase an open option
     * @param optionId The option to purchase
     */
    function purchaseOption(uint256 optionId) external {
        Option storage opt = options[optionId];
        
        if (opt.writer == address(0)) revert OptionNotFound();
        if (opt.state != OptionState.Open) revert AlreadyPurchased();
        if (block.timestamp >= opt.expiry) revert Expired();
        
        // Pay premium to writer
        if (opt.premium > 0) {
            bool success = quoteToken.transferFrom(msg.sender, opt.writer, opt.premium);
            if (!success) revert TransferFailed();
        }
        
        // Record purchase
        opt.buyer = msg.sender;
        opt.state = OptionState.Active;
        buyerOptions[msg.sender].push(optionId);
        
        emit OptionPurchased(optionId, msg.sender);
    }
    
    /*//////////////////////////////////////////////////////////////
                            EXERCISE OPTION
    //////////////////////////////////////////////////////////////*/
    
    /**
     * @notice Exercise an option at expiry
     * @dev Buyer pays strike price, receives collateral
     * @param optionId The option to exercise
     */
    function exerciseOption(uint256 optionId) external {
        Option storage opt = options[optionId];
        
        if (opt.writer == address(0)) revert OptionNotFound();
        if (opt.state != OptionState.Active) revert NotPurchased();
        if (msg.sender != opt.buyer) revert NotBuyer();
        if (block.timestamp < opt.expiry) revert NotExpired();
        if (opt.state == OptionState.Exercised) revert AlreadySettled();
        
        // Mark as exercised
        opt.state = OptionState.Exercised;
        
        // Buyer pays strike to writer
        bool success = quoteToken.transferFrom(msg.sender, opt.writer, opt.strikePrice);
        if (!success) revert TransferFailed();
        
        // Buyer receives collateral
        success = underlyingToken.transfer(msg.sender, opt.collateralAmount);
        if (!success) revert TransferFailed();
        
        emit OptionExercised(optionId, msg.sender, opt.collateralAmount);
    }
    
    /*//////////////////////////////////////////////////////////////
                           EXPIRE / RECLAIM
    //////////////////////////////////////////////////////////////*/
    
    /**
     * @notice Let an option expire and reclaim collateral
     * @dev Only writer can call, only after expiry, only if not exercised
     * @param optionId The option to expire
     */
    function expireOption(uint256 optionId) external {
        Option storage opt = options[optionId];
        
        if (opt.writer == address(0)) revert OptionNotFound();
        if (msg.sender != opt.writer) revert NotWriter();
        if (block.timestamp < opt.expiry) revert NotExpired();
        if (opt.state == OptionState.Exercised || opt.state == OptionState.Expired) {
            revert AlreadySettled();
        }
        
        // Mark as expired
        opt.state = OptionState.Expired;
        
        // Return collateral to writer
        bool success = underlyingToken.transfer(opt.writer, opt.collateralAmount);
        if (!success) revert TransferFailed();
        
        emit OptionExpired(optionId, opt.writer, opt.collateralAmount);
    }
    
    /*//////////////////////////////////////////////////////////////
                              CANCEL
    //////////////////////////////////////////////////////////////*/
    
    /**
     * @notice Cancel an unpurchased option
     * @dev Only writer can call, only before purchase
     * @param optionId The option to cancel
     */
    function cancelOption(uint256 optionId) external {
        Option storage opt = options[optionId];
        
        if (opt.writer == address(0)) revert OptionNotFound();
        if (msg.sender != opt.writer) revert NotWriter();
        if (opt.state != OptionState.Open) revert AlreadyPurchased();
        
        // Mark as cancelled
        opt.state = OptionState.Cancelled;
        
        // Return collateral
        bool success = underlyingToken.transfer(opt.writer, opt.collateralAmount);
        if (!success) revert TransferFailed();
        
        emit OptionCancelled(optionId, opt.writer);
    }
    
    /*//////////////////////////////////////////////////////////////
                             VIEW FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    
    /**
     * @notice Get full option details
     */
    function getOption(uint256 optionId) external view returns (Option memory) {
        return options[optionId];
    }
    
    /**
     * @notice Check if option is purchasable
     */
    function isPurchasable(uint256 optionId) external view returns (bool) {
        Option storage opt = options[optionId];
        return opt.state == OptionState.Open && block.timestamp < opt.expiry;
    }
    
    /**
     * @notice Check if option is exercisable
     */
    function isExercisable(uint256 optionId) external view returns (bool) {
        Option storage opt = options[optionId];
        return opt.state == OptionState.Active && block.timestamp >= opt.expiry;
    }
    
    /**
     * @notice Check if option is reclaimable (expired without exercise)
     */
    function isReclaimable(uint256 optionId) external view returns (bool) {
        Option storage opt = options[optionId];
        return (opt.state == OptionState.Open || opt.state == OptionState.Active)
            && block.timestamp >= opt.expiry;
    }
    
    /**
     * @notice Time until expiry (0 if already expired)
     */
    function timeUntilExpiry(uint256 optionId) external view returns (uint256) {
        Option storage opt = options[optionId];
        if (block.timestamp >= opt.expiry) return 0;
        return opt.expiry - block.timestamp;
    }
    
    /**
     * @notice Get all options written by an address
     */
    function getWriterOptions(address writer) external view returns (uint256[] memory) {
        return writerOptions[writer];
    }
    
    /**
     * @notice Get all options purchased by an address
     */
    function getBuyerOptions(address buyer) external view returns (uint256[] memory) {
        return buyerOptions[buyer];
    }
    
    /**
     * @notice Get count of open options (available to purchase)
     */
    function getOpenOptionsCount() external view returns (uint256 count) {
        for (uint256 i = 0; i < nextOptionId; i++) {
            if (options[i].state == OptionState.Open && block.timestamp < options[i].expiry) {
                count++;
            }
        }
    }
    
    /**
     * @notice Check if buyer would profit from exercising at a given spot price
     * @param optionId The option to check
     * @param spotPrice Current market price of underlying in quote tokens
     * @return profitable Whether exercise is profitable
     * @return profit The profit amount (or 0 if not profitable)
     */
    function wouldProfitAtPrice(
        uint256 optionId,
        uint256 spotPrice
    ) external view returns (bool profitable, uint256 profit) {
        Option storage opt = options[optionId];
        
        // Calculate value received vs cost to exercise
        // Value = collateral * spotPrice (what you can sell for)
        // Cost = strikePrice (what you pay to exercise)
        uint256 value = opt.collateralAmount * spotPrice / 1e18;
        
        if (value > opt.strikePrice) {
            profitable = true;
            profit = value - opt.strikePrice;
        }
    }
}
