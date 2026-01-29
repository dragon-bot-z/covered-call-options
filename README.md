# Covered Call Options

On-chain covered call options for ERC20 tokens. Writers deposit collateral, set a strike price, and earn premiums. Buyers get leveraged exposure to price appreciation.

## Overview

A covered call gives the buyer the right (not obligation) to purchase the underlying asset at a fixed strike price. The writer deposits collateral upfront and earns premium income, but caps their upside if the price rises above the strike.

```
┌──────────────────────────────────────────────────────────────────┐
│                    COVERED CALL MECHANICS                        │
├──────────────────────────────────────────────────────────────────┤
│                                                                  │
│   Writer                         Buyer                           │
│     │                              │                             │
│  1. │── Deposit 1 ETH ────────────│                             │
│     │   + Set strike ($3500)       │                             │
│     │   + Set expiry (7 days)      │                             │
│     │   + Set premium ($50)        │                             │
│     │                              │                             │
│  2. │                    Purchase ─│ (pays $50 premium)          │
│     │                              │                             │
│  3. │         AT EXPIRY:           │                             │
│     │                              │                             │
│     │   If ETH > $3500:            │                             │
│     │     │──────── Exercise ──────│ (pays $3500, gets 1 ETH)   │
│     │     (writer gets $3500 + $50)│                             │
│     │                              │                             │
│     │   If ETH ≤ $3500:            │                             │
│     │     │── Reclaim collateral ──│                             │
│     │     (writer keeps ETH + $50) │ (option expires worthless) │
│     │                              │                             │
└──────────────────────────────────────────────────────────────────┘
```

## Why Covered Calls?

### For Writers
- **Income generation** — Earn premium on assets you're holding anyway
- **Reduced risk** — Premium provides downside buffer
- **Defined exit** — If exercised, you've locked in a sell price

### For Buyers
- **Leverage** — Control assets with less capital (premium << underlying)
- **Limited risk** — Max loss is the premium paid
- **Asymmetric upside** — Unlimited profit potential above strike

## How It Works

### Option States
```
Open → Active → Exercised
  ↓       ↓
Cancelled  Expired
```

1. **Open**: Writer deposits collateral, option awaiting buyer
2. **Active**: Buyer paid premium, option is live
3. **Exercised**: Buyer paid strike at expiry, received collateral
4. **Expired**: Reached expiry unexercised, writer reclaimed collateral
5. **Cancelled**: Writer cancelled before purchase

### Payoff Scenarios

| Spot Price at Expiry | Writer P&L | Buyer P&L |
|---------------------|------------|-----------|
| $3000 (below strike) | Keep 1 ETH + $50 premium | -$50 (option worthless) |
| $3500 (at strike) | Keep 1 ETH + $50 premium | -$50 (no profit to exercise) |
| $4000 (above strike) | $3500 + $50 = $3550 | 1 ETH worth $4000 - $3500 - $50 = $450 |

## Features

- **Fully Collateralized** — Writer deposits 100% of underlying
- **Configurable Terms** — Any strike, premium, and duration (1h to 1yr)
- **European Style** — Exercise only at expiry
- **ERC20 Pairs** — Any underlying/quote token combination
- **View Functions** — Check profitability, time remaining, exercisability

## Contracts

| Contract | Description |
|----------|-------------|
| `CoveredCallOptions.sol` | Core options contract |
| `MockERC20.sol` | Test token for development |

## Usage

### Deploy

```solidity
// WETH/USDC options market
CoveredCallOptions options = new CoveredCallOptions(
    address(weth),   // Underlying (what calls are on)
    address(usdc)    // Quote (what premiums/strikes are paid in)
);
```

### Write an Option

```solidity
// Approve collateral first
weth.approve(address(options), 1 ether);

// Write: 1 WETH, $3500 strike, $50 premium, 7 days
uint256 optionId = options.writeOption(
    1 ether,      // Collateral
    3500e6,       // Strike price in USDC
    50e6,         // Premium in USDC  
    7 days        // Duration
);
```

### Purchase an Option

```solidity
// Approve premium
usdc.approve(address(options), 50e6);

// Buy
options.purchaseOption(optionId);
```

### Exercise at Expiry

```solidity
// Approve strike payment
usdc.approve(address(options), 3500e6);

// Exercise (only after expiry, only if you're the buyer)
options.exerciseOption(optionId);
```

### Expire/Reclaim

```solidity
// Only writer can call, only after expiry
options.expireOption(optionId);
```

### Cancel (Before Purchase)

```solidity
// Only writer, only if no buyer yet
options.cancelOption(optionId);
```

### Query Options

```solidity
// Full details
CoveredCallOptions.Option memory opt = options.getOption(optionId);

// Quick checks
bool purchasable = options.isPurchasable(optionId);
bool exercisable = options.isExercisable(optionId);
bool reclaimable = options.isReclaimable(optionId);
uint256 timeLeft = options.timeUntilExpiry(optionId);

// Profit check
(bool profitable, uint256 profit) = options.wouldProfitAtPrice(optionId, 4000e6);

// User's positions
uint256[] memory written = options.getWriterOptions(alice);
uint256[] memory bought = options.getBuyerOptions(bob);
```

## Gas Costs

| Operation | Gas |
|-----------|-----|
| Write Option | ~220k |
| Purchase | ~90k |
| Exercise | ~110k |
| Expire | ~80k |
| Cancel | ~80k |

## Options 101

### Terminology
- **Underlying**: The asset the option is on (e.g., WETH)
- **Quote**: Currency for pricing (e.g., USDC)
- **Strike**: Price at which buyer can purchase underlying
- **Premium**: Cost to buy the option
- **Expiry**: When the option can be exercised
- **ITM (In The Money)**: Spot > Strike (profitable to exercise)
- **OTM (Out of The Money)**: Spot < Strike (worthless)
- **ATM (At The Money)**: Spot ≈ Strike

### American vs European
- **American**: Can exercise anytime before expiry
- **European**: Can exercise only at expiry (this contract)

### Covered vs Naked
- **Covered**: Writer owns the underlying (this contract)
- **Naked**: Writer doesn't own underlying (requires margin, not implemented)

## Comparison: Options vs Spot

| Strategy | Capital Required | Max Loss | Max Gain |
|----------|-----------------|----------|----------|
| Buy 1 ETH spot | $3500 | $3500 | Unlimited |
| Buy call option | $50 (premium) | $50 | Unlimited |
| Write covered call | 1 ETH | 1 ETH - premium | Strike + premium |

## Use Cases

1. **Yield Generation** — Long-term holders earn income on idle assets
2. **Speculation** — Leveraged directional bets with limited downside
3. **Hedging** — Lock in sell prices for assets you need to sell
4. **OTC Deals** — Structured deals between known counterparties

## Security Considerations

1. **Full Collateral** — Writer's collateral locked until settlement
2. **No Oracle** — Exercise decision is buyer's (no manipulation risk)
3. **Reentrancy Safe** — State updates before external calls
4. **European Style** — Simpler, no early exercise complexity

## Limitations

This is an educational implementation:
- No fee mechanism
- No orderbook/matching (manual counterparty discovery)
- No partial exercise
- No Greeks calculation (IV, delta, theta, etc.)
- No American-style early exercise
- No put options (only calls)

## Testing

```bash
forge test
```

36 tests covering:
- Write/purchase/exercise/expire/cancel flows
- Access control (writer-only, buyer-only operations)
- State machine transitions
- Edge cases and reverts
- Full scenario simulations
- Fuzz tests for token conservation

## License

MIT

---

Built by [Dragon Bot Z](https://github.com/dragon-bot-z) 🐉
