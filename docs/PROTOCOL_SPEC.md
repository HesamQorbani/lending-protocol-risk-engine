# Lending Protocol Risk Engine
## Protocol Specification — Version 1.0

**Status:** Initial Technical Specification
**Language:** Solidity 0.8.24
**Framework:** Foundry 1.9.0
**Dependency:** OpenZeppelin Contracts v5.7.0
**Project Type:** Educational DeFi Lending Protocol

---

# 1. Project Overview

## 1.1 Purpose

This project implements an educational decentralized lending protocol.

The implemented Version 1 allows:

- Liquidity providers to deposit a debt asset and receive shares.
- Borrowers to deposit collateral and borrow the debt asset.
- Borrowers to repay their outstanding debt.
- The protocol to accrue interest over time.
- The RiskEngine to evaluate borrower health and identify positions below the liquidation threshold.

Liquidation execution is not implemented in Version 1. Liquidation parameters and eligibility calculations are present, but no contract currently collects repayment from a liquidator or transfers collateral to one.

The primary engineering goals are:

- Correct financial accounting.
- Explicit risk management.
- Safe token transfers.
- Reliable interest calculations.
- Comprehensive unit, fuzz, and invariant testing.
- Clear separation of responsibilities.

This project is educational and is not intended for production deployment without independent security audits and further engineering.

# 2. Scope and Assets

## 2.1 Supported Assets

Version 1 supports exactly two ERC20 assets:

1. **Collateral Token:** deposited by borrowers as security.
2. **Debt Token:** supplied by lenders and borrowed by borrowers.

The two assets must be different.

Each asset has a configured decimal count. The implementation must validate token decimal assumptions during initialization.

## 2.2 Protocol Participants

| Participant | Responsibility |
|---|---|
| Lender | Supplies debt tokens and receives lender shares |
| Borrower | Deposits collateral and borrows debt tokens |
| Protocol Admin | Configures protocol risk parameters |
| Liquidator | Future participant; liquidation execution is not implemented in Version 1 |

# 3. Contract Architecture

## 3.1 LendingPool

The central contract responsible for:

- Supplying and withdrawing liquidity.
- Depositing and withdrawing collateral.
- Borrowing debt tokens.
- Repaying outstanding debt.
- Accruing interest.
- Maintaining lender and borrower accounting.
- Emitting protocol events.

Liquidation execution is outside the Version 1 LendingPool scope.

All external token transfers must use OpenZeppelin SafeERC20.

Functions that perform sensitive state changes and external token interactions must use appropriate reentrancy protection.

## 3.2 RiskEngine

Responsible for:

- Calculating collateral value.
- Calculating debt value.
- Enforcing Loan-to-Value limits.
- Calculating Health Factor.
- Determining whether a borrower can withdraw collateral.
- Determining whether a position is eligible for liquidation.

It must not independently custody user assets.

## 3.3 InterestRateModel

Responsible for calculating the annual borrowing interest rate based on liquidity utilization.

The model uses a kink-based utilization curve.

## 3.4 PriceOracle

Responsible for providing normalized asset prices.

Requirements:

- Prices must be positive.
- Price timestamps must be valid.
- Stale prices must be rejected.
- Unsupported assets must be rejected.
- Oracle configuration must be controlled by an authorized account.

All prices returned to the RiskEngine must use 18 decimal precision.

## 3.5 ProtocolConfig

Responsible for managing protocol risk parameters.

Administrative operations must be access-controlled and emit events.

Risk parameter changes must satisfy validation rules and must not create invalid configurations.

# 4. Core Accounting Model

## 4.1 Accounting Units

The protocol uses:

- `WAD = 1e18` for fixed-point calculations.
- `RAY = 1e27` for the borrow index.
- `SECONDS_PER_YEAR = 365 days`.

All calculations must explicitly document their rounding direction.

Solidity integer division truncates toward zero. This behavior must be considered in every financial calculation.

## 4.2 Lender Shares

Lenders receive shares representing proportional claims on the pool's accounted assets.

The pool uses internal cash accounting:

`availableCash = accountedCash`

`totalAssets = accountedCash + totalDebt`

Direct ERC20 transfers to the pool do not increase `accountedCash` and are not recognized as lender deposits or lender assets.

Actual token balances must still be checked before outgoing transfers.

Collateral tokens are never included in lender assets.

Version 1 does not support fee-on-transfer or rebasing debt tokens.

No protocol fees or reserve deductions are included in Version 1.

### Virtual Offsets

All lender share conversions use:

`VIRTUAL_ASSETS = 1`

`VIRTUAL_SHARES = 1e6`

These constants are expressed in raw accounting units.

### Deposit

For a deposit amount `assets`:

`shares = floor(assets * (totalSupply + VIRTUAL_SHARES) / (totalAssets + VIRTUAL_ASSETS))`

The calculation uses accounting values before the deposit.

The protocol must reject zero-asset and zero-share deposits.

The actual received token amount must equal the requested amount. Unsupported transfer behavior must revert.

### Withdraw

For a requested withdrawal amount `assets`:

`shares = ceil(assets * (totalSupply + VIRTUAL_SHARES) / (totalAssets + VIRTUAL_ASSETS))`

The protocol must verify:

- The lender owns enough shares.
- `accountedCash` is sufficient.
- The actual debt-token balance is sufficient for transfer.
- The withdrawal does not violate accounting constraints.

Shares must be burned before the external transfer.

### Share-to-Asset Conversion

`assets = floor(shares * (totalAssets + VIRTUAL_ASSETS) / (totalSupply + VIRTUAL_SHARES))`

### Rounding and Donation Rules

- Deposit share calculations round down.
- Withdrawal share calculations round up.
- Share-to-asset calculations round down.
- Zero-share deposits revert.
- Direct token donations do not change `accountedCash` or `totalAssets`.
- Donations remain unaccounted surplus and are not withdrawable as lender assets in Version 1.
- Virtual offsets mitigate share inflation but do not replace correct accounting.
- All conversions must use full-precision multiplication and division.

## 4.3 Borrow Shares

Borrower debt is represented using borrow shares.

The protocol maintains:

- `totalBorrowShares`
- `borrowShares[borrower]`
- `borrowIndex`

The initial borrow index is:

`borrowIndex = RAY`

A borrower's debt is:

`borrowerDebt = ceil(borrowShares[borrower] * borrowIndex / RAY)`

Aggregate debt is:

`totalDebt = ceil(totalBorrowShares * borrowIndex / RAY)`

Aggregate debt is calculated from aggregate shares and must never require iterating over borrowers.

### Borrowing

For a requested borrowing amount `assets`:

`sharesToMint = ceil(assets * RAY / borrowIndex)`

Calculate the borrower's debt increase:

`actualBorrowerDebtIncrease = borrowerDebtAfter - borrowerDebtBefore`

Calculate the aggregate debt increase:

`actualTotalDebtIncrease = totalDebtAfter - totalDebtBefore`

The protocol must ensure:

- `actualBorrowerDebtIncrease >= assets`.
- `actualTotalDebtIncrease >= assets`.
- The pool transfers exactly the requested amount, not the rounded-up debt increase.
- The borrower is charged according to the increase in their individually rounded debt.
- Aggregate debt is updated using aggregate borrow shares.
- The difference between aggregate and individual debt accounting is measured and tested.

### Repayment

The repayment function uses a maximum repayment amount.

For a partial repayment:

`sharesToBurn = floor(repaymentLimit * RAY / borrowIndex)`

Calculate:

`actualRepayment = borrowerDebtBefore - borrowerDebtAfter`

The protocol must ensure:

- `sharesToBurn` does not exceed the borrower's shares.
- `actualRepayment` is greater than zero.
- `actualRepayment <= repaymentLimit`.
- Exactly `actualRepayment` tokens are collected.
- Exactly `sharesToBurn` are burned.

If the repayment limit is greater than or equal to the current borrower debt, the protocol performs a full repayment and burns all remaining borrower shares.

### Rounding Difference

Because each borrower's debt is rounded independently:

`sumOfIndividualDebts >= totalDebt`

For `n` active borrowers, the difference must satisfy:

`0 <= sumOfIndividualDebts - totalDebt <= n - 1`

This bound assumes all borrower debts use the same borrow index and upward rounding.

The production contract must calculate aggregate debt without iterating over borrowers. The bounded test harness may track individual borrowers to verify the rounding difference.

Tests must cover multiple borrowers, different borrow indexes, repeated borrowing and repayment, full repayment, and rounding boundaries.


# 5. Interest Accrual

## 5.1 Utilization

Utilization measures how much of the pool's capital is currently borrowed.

`utilization = totalDebt / totalAssets`

In fixed-point arithmetic:

`utilizationWad = totalDebt * WAD / totalAssets`

If `totalAssets == 0`, utilization must be zero.

Utilization must never exceed `WAD`.

## 5.2 Interest Rate Model

The initial model uses a kink-based interest rate curve.

Initial parameters:

| Parameter | Value |
|---|---:|
| Optimal utilization | 80% |
| Base annual rate | 2% |
| Rate slope below kink | 10% |
| Rate slope above kink | 100% |

All rates use WAD precision.

Below or at the optimal utilization:

`rate = baseRate + slope1 * utilization / optimalUtilization`

Above optimal utilization:

`rate = baseRate + slope1 + slope2 * (utilization - optimalUtilization) / (WAD - optimalUtilization)`

The implementation must validate:

- `0 < optimalUtilization < WAD`
- All rate parameters are within accepted bounds.
- The resulting rate cannot overflow calculations.

## 5.3 Borrow Index Update

The borrow index accrues interest over elapsed time.

The model uses linear per-second interest accrual for Version 1.

`scaledRate = floor(oldBorrowIndex * annualRate / WAD)`

`indexIncrease = floor(scaledRate * elapsedTime / SECONDS_PER_YEAR)`

`newBorrowIndex = oldBorrowIndex + indexIncrease`

Both division operations round down independently. The implementation must preserve this two-stage rounding behavior.

The index must never decrease.

The accrual timestamp must never move backward. The implementation uses checked arithmetic when calculating elapsed time, so an earlier timestamp causes the transaction to revert.

The implementation must define and test the exact rounding behavior.

Interest accrual must happen before operations whose results depend on current debt, including borrowing, repayment, and withdrawal eligibility.

The project must document any limitations caused by linear interest approximation.

# 6. Risk Management

## 6.1 Loan-to-Value (LTV)

Initial maximum LTV:

`MAX_LTV = 75%`

The maximum borrow value is:

`maximumBorrowValue = collateralValue * MAX_LTV / WAD`

Borrowing must be rejected if the resulting debt value exceeds the permitted amount.

## 6.2 Liquidation Threshold

Initial liquidation threshold:

`LIQUIDATION_THRESHOLD = 80%`

The liquidation threshold must be greater than the maximum LTV.

A borrower may be prevented from borrowing further before becoming liquidatable.

## 6.3 Health Factor

Health Factor measures the safety of a borrower's position.

`healthFactor = collateralValue * liquidationThreshold / debtValue`

The calculation uses WAD precision.

If debt is zero:

`healthFactor = type(uint256).max`

A position is:

- Healthy when `healthFactor >= WAD`.
- Liquidatable when `healthFactor < WAD`.

All values must be calculated using validated oracle prices.

## 6.4 Collateral Withdrawal

A borrower may withdraw collateral only if the remaining collateral supports the current outstanding debt.

The protocol must calculate the resulting Health Factor after the requested withdrawal.

If the withdrawal makes the position unhealthy, it must revert.

# 7. Liquidation Scope

## 7.1 Implemented: Liquidation Eligibility

Version 1 implements liquidation eligibility calculations in `RiskEngine`.

A position is considered liquidatable when:

`healthFactor < WAD`

A healthy position, where `healthFactor >= WAD`, is not classified as liquidatable.

The implementation exposes eligibility information only. It does not execute a liquidation transaction.

## 7.2 Configured Parameters

`ProtocolConfig` stores and validates the following parameters:

- Liquidation threshold.
- Close factor.
- Liquidation bonus.

These parameters are configuration data. Their presence does not mean that liquidation execution is implemented.

## 7.3 Not Implemented: Liquidation Execution

The following operations are explicitly outside Version 1:

1. Collecting debt tokens from a liquidator.
2. Accruing interest as part of a liquidation transaction.
3. Burning or reducing borrower debt shares through liquidation.
4. Calculating and transferring seized collateral.
5. Paying a liquidation bonus.
6. Enforcing the close factor during an executed liquidation.
7. Emitting an execution event for a completed liquidation.

No `liquidate` function currently exists in `LendingPool`.

These operations require a separate implementation and dedicated unit, fuzz, invariant, and integration tests before they can be described as supported features.

The configured close factor and liquidation bonus are retained for a future implementation. They must not be presented as active execution rules in Version 1.

---

# 8. Oracle Requirements

The oracle must provide:

- Positive asset prices.
- 18-decimal normalized prices.
- Last update timestamps.
- Valid asset identifiers.

The protocol must reject:

- Zero prices.
- Future timestamps.
- Stale prices.
- Unsupported assets.
- Invalid or missing price data.

Initial maximum price age:

`MAX_PRICE_AGE = 1 hours`

The maximum age must be configurable within validated limits.

A production implementation would require additional oracle security measures, including source diversity and manipulation resistance. These are outside Version 1.

# 9. Security Requirements

The implementation must address the following risks:

1. Reentrancy.
2. Integer overflow and underflow.
3. Incorrect rounding.
4. Stale or invalid oracle prices.
5. Borrowing beyond collateral limits.
6. Withdrawing collateral from unhealthy positions.
7. Incorrect interest accrual.
8. Incorrect lender share accounting.
9. Incorrect borrower debt accounting.
10. Unauthorized configuration changes.
11. Insufficient liquidity.
12. Incorrect liquidation-eligibility classification by the RiskEngine.
13. Unexpected ERC20 transfer behavior.
14. Denial of service caused by invalid configuration.

Liquidation execution risks, including excessive collateral seizure and incorrect debt settlement, remain future-work items because execution is not implemented in Version 1.

Required protections:

- Solidity 0.8.x checked arithmetic.
- OpenZeppelin SafeERC20.
- OpenZeppelin ReentrancyGuard.
- Access control for administrative operations.
- Explicit input validation.
- Conservative rounding.
- Strict oracle validation.
- Checks-Effects-Interactions where applicable.

No security claim may be made without supporting tests and review.

# 10. Testing Strategy

## 10.1 Unit Tests

Unit tests must cover:

- Initial configuration.
- Lender deposit.
- Lender withdrawal.
- Borrower collateral deposit.
- Collateral withdrawal.
- Borrowing.
- Partial repayment.
- Full repayment.
- Interest accrual.
- Utilization calculation.
- Health Factor calculation.
- Liquidation-eligibility classification.
- Oracle validation.
- Access control.
- Invalid input handling.

## 10.2 Fuzz Tests

Fuzz tests must explore:

- Deposit and withdrawal amounts.
- Borrow and repayment amounts.
- Different collateral values.
- Different oracle prices.
- Different elapsed times.
- Different utilization levels.
- Different borrower positions.

Fuzz tests must verify accounting consistency and rejection of invalid states.

## 10.3 Invariant Tests

Required invariants include:

1. Total borrower shares equal the sum of tracked borrower shares.
2. Total lender shares equal the sum of tracked lender shares in test scenarios.
3. Borrow index never decreases.
4. Total debt never becomes negative.
5. Debt shares cannot be burned beyond the borrower's balance.
6. Lender withdrawals cannot exceed available liquidity.
7. A borrower cannot borrow beyond the configured LTV.
8. The RiskEngine classifies positions consistently around the liquidation threshold.
9. Collateral cannot be withdrawn if the resulting position violates risk limits.
10. Protocol accounting remains consistent after sequences of operations.

The test harness must account for rounding and must not assert mathematically false equalities where rounding differences are expected.

## 10.4 Gas Tests

Gas snapshots should be recorded for important operations:

- Deposit.
- Withdraw.
- Borrow.
- Repay.

Gas results must be measured and reported, not estimated.

# 11. Development and Quality Standards

The project must follow:

- Solidity 0.8.24.
- Foundry.
- OpenZeppelin Contracts v5.7.0.
- Clear naming conventions.
- Small and maintainable functions.
- Explicit custom errors.
- Events for important state transitions.
- NatSpec documentation for public interfaces.
- Consistent formatting.
- Reproducible builds.
- Automated CI.

Required checks:

```bash
forge fmt --check
forge build
forge test
forge coverage
```

Additional checks may include:

```bash
forge test --gas-report
forge snapshot
```

Static-analysis warnings must be reviewed individually. A tool warning is not automatically a proven vulnerability.

# 12. Explicit Version 1 Limitations

The following features are intentionally excluded:

- Multiple collateral markets.
- Multiple debt assets.
- Flash loans.
- Governance tokens.
- Protocol revenue distribution.
- Liquidation execution, including debt settlement and collateral seizure.
- Complex liquidation auctions.
- Cross-chain functionality.
- Automated leverage.
- Production-grade oracle aggregation.
- Upgradeable proxy architecture.

These features must not be added until the core accounting, risk engine, and tests are complete.

# 13. Acceptance Criteria

Version 1 is considered technically complete only when:

1. All contracts and features explicitly included in the implemented Version 1 scope are implemented.
2. Financial calculations have documented rounding behavior.
3. Unit tests cover all core operations.
4. Fuzz tests cover critical input ranges.
5. Invariant tests validate accounting properties.
6. No unexplained test failures remain.
7. Build and formatting checks pass.
8. CI is configured and verified.
9. README and technical documentation match the implementation.
10. Known limitations and unresolved risks are documented.
11. A final code review is completed.

Passing tests alone does not prove the protocol is secure.

# 14. Accounting Clarifications — Mandatory Implementation Rules

This section takes precedence over any conflicting or ambiguous accounting description above.

## 14.1 Borrower Debt and Aggregate Debt

The protocol uses a global borrow index and borrower-specific borrow shares.

For an individual borrower:

`borrowerDebt = ceil(borrowShares[borrower] * borrowIndex / RAY)`

For the entire pool:

`totalDebt = ceil(totalBorrowShares * borrowIndex / RAY)`

These values can differ slightly because each calculation rounds independently.

The implementation must:
- Use aggregate debt for pool utilization and lender asset accounting.
- Use borrower debt for individual health and repayment calculations.
- Never assume that the sum of individually rounded debts exactly equals aggregate debt.
- Document the resulting minimal rounding dust.
- Test that rounding differences cannot create unbacked withdrawals or excess borrowing.

## 14.2 Borrowing Amount and Share Minting

For a requested borrow amount `requestedAssets`:

`sharesToMint = ceil(requestedAssets * RAY / borrowIndex)`

Calculate the borrower's debt before and after minting shares:

`borrowerDebtBefore = ceil(oldBorrowShares * borrowIndex / RAY)`

`borrowerDebtAfter = ceil((oldBorrowShares + sharesToMint) * borrowIndex / RAY)`

`actualBorrowerDebtIncrease = borrowerDebtAfter - borrowerDebtBefore`

Calculate aggregate debt before and after minting shares:

`totalDebtBefore = ceil(totalBorrowShares * borrowIndex / RAY)`

`totalDebtAfter = ceil((totalBorrowShares + sharesToMint) * borrowIndex / RAY)`

`actualTotalDebtIncrease = totalDebtAfter - totalDebtBefore`

The protocol must ensure:

- `actualBorrowerDebtIncrease >= requestedAssets`.
- `actualTotalDebtIncrease >= requestedAssets`.
- The pool transfers exactly `requestedAssets`.
- The borrower is charged according to `actualBorrowerDebtIncrease`.
- Aggregate pool accounting uses `actualTotalDebtIncrease`.
- The difference between the two debt increases is measured in tests and is not assumed to be zero.

The borrow operation must also satisfy collateral, liquidity, and risk constraints before transferring tokens.

## 14.3 Partial and Full Repayment

The public repayment function uses a maximum repayment amount, named `repaymentLimit`.

First calculate the borrower's current debt:

`borrowerDebtBefore = ceil(oldBorrowShares * borrowIndex / RAY)`

If `repaymentLimit >= borrowerDebtBefore`:

- Collect exactly `borrowerDebtBefore`.
- Burn all remaining borrower shares.
- Set the borrower's shares to zero.

For a partial repayment:

`sharesToBurn = floor(repaymentLimit * RAY / borrowIndex)`

Reject the operation if `sharesToBurn == 0` or `sharesToBurn > oldBorrowShares`.

Calculate:

`borrowerDebtAfter = ceil((oldBorrowShares - sharesToBurn) * borrowIndex / RAY)`

`actualRepayment = borrowerDebtBefore - borrowerDebtAfter`

The protocol must ensure:

- `actualRepayment > 0`.
- `actualRepayment <= repaymentLimit`.
- Exactly `actualRepayment` debt tokens are collected.
- Exactly `sharesToBurn` are burned.
- Aggregate borrow shares are reduced by the same number of burned shares.

Also calculate aggregate debt before and after burning shares:

`totalDebtBefore = ceil(totalBorrowSharesBefore * borrowIndex / RAY)`

`totalDebtAfter = ceil(totalBorrowSharesAfter * borrowIndex / RAY)`

`actualTotalDebtDecrease = totalDebtBefore - totalDebtAfter`

Do not assume `actualTotalDebtDecrease` equals `actualRepayment`. Their difference must be measured and tested because aggregate and individual debt use separate upward-rounding calculations.

Tests must cover repayment below one share unit, partial repayment, exact full repayment, repayment above current debt, multiple borrowers, and different borrow indexes.

## 14.4 Interest Rate Timing

The protocol must store `currentBorrowRate` as the rate applicable since the previous accrual checkpoint.

At each operation that changes cash or debt:

1. Accrue interest using the previously stored `currentBorrowRate`.
2. Update the borrow index and accrual timestamp.
3. Perform the operation's accounting changes.
4. Recalculate utilization using the updated cash and aggregate debt.
5. Calculate and store the next `currentBorrowRate`.

The newly calculated rate applies only to time elapsed after this checkpoint.

This prevents a transaction from retroactively applying a new utilization rate to a period during which the previous utilization was in effect.

The implementation must reject timestamps earlier than the last accrual timestamp.

## 14.5 Pool Asset Accounting

Version 1 uses internal cash accounting.

`availableCash = accountedCash`

`totalAssets = accountedCash + totalDebt`

`accountedCash` is updated only by recognized protocol operations.

- Lender deposits increase `accountedCash` by the exact amount received.
- Lender withdrawals decrease `accountedCash` by the amount transferred.
- Borrowing decreases `accountedCash` by the amount transferred.
- Repayment increases `accountedCash` by the exact amount received.
- Direct token donations do not change `accountedCash`.
- Interest accrual increases aggregate debt without increasing cash.

Before outgoing transfers, the actual ERC20 balance must be sufficient.

The implementation must reject unsupported fee-on-transfer and rebasing token behavior.

Collateral balances are never included in lender assets.

A lender withdrawal must never exceed `accountedCash`.

## 14.6 Required Accounting Invariants

The implementation and tests must verify:

1. `totalBorrowShares` equals the sum of borrower shares in the bounded test harness.
2. Full repayment leaves zero borrower shares.
3. Borrow index never decreases.
4. Borrowing never transfers more debt tokens than accounted and actual available liquidity.
5. Withdrawals never exceed `accountedCash`.
6. Aggregate debt is calculated from aggregate borrow shares without iterating over borrowers.
7. Individual borrower debt uses upward rounding.
8. Partial repayment never burns more shares than the borrower owns.
9. Interest accrual uses the rate stored at the previous checkpoint.
10. Direct donations do not change `accountedCash` or `totalAssets`.
11. Actual token balances remain sufficient for recognized outgoing transfers.
12. Aggregate debt and the sum of individually rounded debts are not incorrectly asserted to be equal.
13. Rounding differences are measured and tested under multiple borrower counts and borrow indexes.
14. All recognized deposits and repayments increase accounted cash only by the exact amount received.
15. All recognized withdrawals and borrow transfers decrease accounted cash by the exact amount transferred.

16. **Bounded Borrower Rounding Gap**

    Define the rounding gap as:

    `G = sum(individual borrower debts) - aggregate debt`

    Where:
    - Individual borrower debt is rounded up separately.
    - Aggregate debt is calculated from total borrow shares and rounded up once.
    - Only borrowers with non-zero borrow shares count as active borrowers.

    The following property must always hold:

    `0 <= G <= activeBorrowerCount - 1`

    This difference is a consequence of independent upward rounding. It must be measured and tested, not assumed to be zero.


The test harness may track individual borrowers to verify share sums. Production accounting must not require iterating over all borrowers.

## 14.7 Lender Share Inflation and Donation Protection

The lender share conversion mechanism must mitigate donation-based share inflation attacks.

Version 1 uses virtual assets and virtual shares in every lender share conversion.

Initial constants:

- `VIRTUAL_ASSETS = 1`
- `VIRTUAL_SHARES = 1e6`

These values are expressed in raw accounting units.

For deposits:

`shares = floor(assets * (totalSupply + VIRTUAL_SHARES) / (totalAssets + VIRTUAL_ASSETS))`

For withdrawals:

`shares = ceil(assets * (totalSupply + VIRTUAL_SHARES) / (totalAssets + VIRTUAL_ASSETS))`

For share-to-asset conversions:

`assets = floor(shares * (totalAssets + VIRTUAL_ASSETS) / (totalSupply + VIRTUAL_SHARES))`

Requirements:

- All conversions must use the same virtual offset constants.
- Multiplication and division must use full-precision arithmetic.
- Zero-share deposits must revert.
- Direct token donations must not increase `accountedCash` or lender `totalAssets`.
- Actual token balances must still be checked before outgoing transfers.
- Donations remain unaccounted surplus in Version 1.
- The implementation must document the effect of virtual offsets and raw token units.
- Tests must cover first deposits, tiny deposits, direct donations, subsequent deposits, withdrawals, and rounding boundaries.

Virtual offsets mitigate donation-based share inflation; they do not replace comprehensive accounting and security review.

---

**End of Specification — Version 1.0**
