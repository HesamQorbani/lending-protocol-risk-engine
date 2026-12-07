[![CI](https://github.com/HesamQorbani/lending-protocol-risk-engine/workflows/CI/badge.svg)](https://github.com/HesamQorbani/lending-protocol-risk-engine/actions/workflows/test.yml)
# Lending Protocol Risk Engine

An educational DeFi lending protocol built with Solidity and Foundry, focused on lending accounting, collateral risk evaluation, interest accrual, and invariant-driven testing.

> **Project status:** Educational Version 1.0. Not audited and not intended for production deployment.
>
> **Scope note:** The RiskEngine evaluates liquidation eligibility, but liquidation execution is not implemented. The protocol does not currently collect liquidation repayments or transfer seized collateral.

## Overview

The protocol supports two ERC20 assets:

- **Debt asset:** supplied by lenders and borrowed by users.
- **Collateral asset:** deposited by borrowers to secure their debt.

Lenders receive shares representing their proportional claim on accounted pool assets. Borrowers deposit collateral, borrow debt tokens, accrue interest, and repay their debt.

The project emphasizes explicit accounting rules, conservative rounding, oracle validation, and automated testing.

## Implemented Features

- Lender deposits and withdrawals.
- Borrower collateral deposits and withdrawals.
- Collateral-backed borrowing.
- Partial and full debt repayment.
- Borrow-index-based interest accrual.
- Kink-based interest rate model.
- Oracle price and timestamp validation.
- LTV and Health Factor calculations.
- Liquidation-eligibility checks.
- Configurable protocol risk parameters.
- Virtual assets and virtual shares for donation-based share-inflation mitigation.
- Reentrancy protection for sensitive pool operations.
- Unit, fuzz, and invariant tests.

## Explicitly Out of Scope

The following features are not implemented in Version 1:

- Liquidation execution and collateral seizure.
- Liquidator repayment settlement.
- Multiple collateral or debt markets.
- Flash loans.
- Cross-chain functionality.
- Production-grade oracle aggregation.
- Upgradeable proxy architecture.

The presence of liquidation-related configuration parameters does not imply that liquidation execution is supported.

## Architecture

| Component | Responsibility |
|---|---|
| `LendingPool` | Lender accounting, collateral custody, borrowing, repayment, and interest accrual |
| `RiskEngine` | Collateral valuation, LTV checks, Health Factor, and liquidation eligibility |
| `InterestRateModel` | Kink-based borrowing rate calculation |
| `PriceOracle` | Asset price data and timestamp validation |
| `ProtocolConfig` | Protocol risk parameter storage and validation |
| `LendingMath` | Full-precision arithmetic and rounding-aware calculations |

## Technical Stack

- Solidity `0.8.24`
- Foundry `1.9.0`
- OpenZeppelin Contracts `5.7.0`
- forge-std `1.17.0`

## Key Accounting Design

### Borrower and Aggregate Debt

Borrower debt and aggregate pool debt are calculated independently using upward rounding:

- Borrower debt: `ceil(borrowShares * borrowIndex / RAY)`
- Aggregate debt: `ceil(totalBorrowShares * borrowIndex / RAY)`

Because rounding is applied independently, the sum of individual borrower debts can differ slightly from aggregate debt.

### Lender Accounting

The pool uses internal `accountedCash` rather than treating every direct token transfer as a lender deposit.

Direct donations do not increase accounted lender assets.

Virtual assets and virtual shares are used in lender share conversions to mitigate donation-based share inflation.

### Interest Accrual

The borrow index uses linear per-second interest accrual for Version 1. The implementation documents and tests rounding behavior and the limitations of this approximation.

## Requirements

Install:

- Git
- Foundry
- WSL2 with Ubuntu (or another supported Linux environment)

Check the installed Foundry version:

```bash
forge --version
```

## Setup

Clone the repository with its submodules:

```bash
git clone --recurse-submodules <repository-url>
cd lending-protocol-risk-engine
```

If the repository was cloned without submodules:

```bash
git submodule update --init --recursive
```

## Build

```bash
forge build
```

## Tests

Run the complete test suite:

```bash
forge test -vv
```

Run formatting validation:

```bash
forge fmt --check
```

Run coverage:

```bash
forge coverage
```

Run gas reporting:

```bash
forge test --gas-report
```

## Security and Limitations

This repository is an educational engineering project, not a security audit.

Passing tests does not prove the absence of vulnerabilities. The implementation has not been independently audited and should not be used to custody real assets.

Important limitations include:

- Liquidation execution is not implemented.
- Oracle security is limited to the validation implemented in this version.
- Linear interest accrual is an approximation.
- Fee-on-transfer and rebasing debt tokens are not supported.
- Production deployment requires additional engineering, threat modeling, and independent security review.

## Documentation

See [`docs/PROTOCOL_SPEC.md`](docs/PROTOCOL_SPEC.md) for the protocol specification, accounting rules, implementation scope, and Version 1 limitations.

## License

No license file is currently provided. The project is not
distributed under an open-source license, and permissions
for reuse, modification, and redistribution have not been granted.
