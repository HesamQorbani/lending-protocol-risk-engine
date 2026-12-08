// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

import { IInterestRateModel } from "./interfaces/IInterestRateModel.sol";
import { IProtocolConfig } from "./interfaces/IProtocolConfig.sol";
import { LendingMath } from "./libraries/LendingMath.sol";
import { RiskEngine } from "./RiskEngine.sol";

/// @title LendingPool
/// @notice Educational single-collateral, single-debt-asset lending pool.
/// @dev Implements lender accounting, collateral management, borrowing,
///      repayment and interest-index accrual. Liquidation is a separate stage.
contract LendingPool is ReentrancyGuard {
    using SafeERC20 for IERC20;

    uint256 public constant WAD = 1e18;
    uint256 public constant RAY = 1e27;
    uint256 public constant SECONDS_PER_YEAR = 365 days;

    uint256 public constant VIRTUAL_ASSETS = 1;
    uint256 public constant VIRTUAL_SHARES = 1e6;

    // Must remain consistent with the maximum rate supported by InterestRateModel.
    uint256 public constant MAX_BORROW_RATE = 5e18;

    IERC20 public immutable debtToken;
    IERC20 public immutable collateralToken;

    RiskEngine public immutable riskEngine;
    IInterestRateModel public immutable interestRateModel;
    IProtocolConfig public immutable protocolConfig;

    // Lender accounting.
    mapping(address account => uint256 shares) public balanceOf;
    uint256 public totalSupply;

    // Recognized pool cash. Direct donations are excluded.
    uint256 public accountedCash;

    // Collateral accounting.
    mapping(address account => uint256 amount) public collateralBalance;

    // Borrow accounting.
    mapping(address account => uint256 shares) public borrowShares;
    uint256 public totalBorrowShares;
    uint256 public borrowIndex = RAY;

    // The stored rate applies to the elapsed period before the next accrual.
    uint256 public currentBorrowRate;
    uint256 public lastAccrualTimestamp;

    struct BorrowCalculation {
        uint256 shares;
        uint256 borrowerDebtAfter;
        uint256 borrowerDebtIncrease;
        uint256 aggregateDebtIncrease;
    }

    struct RepaymentCalculation {
        uint256 shares;
        uint256 borrowerSharesAfter;
        uint256 actualRepaid;
        uint256 aggregateSharesAfter;
        uint256 aggregateDebtDecrease;
    }

    error InvalidAddress();
    error InvalidAssetPair();
    error ConfigMismatch();
    error ZeroAmount();
    error ZeroShares();
    error InsufficientShares();
    error InsufficientCollateral();
    error InsufficientLiquidity();
    error InvalidReceiver();
    error UnsupportedTransferFee();
    error InvalidBorrowRate();
    error BorrowNotAllowed();
    error WithdrawalNotAllowed();
    error NoDebt();

    event Supplied(
        address indexed supplier, address indexed receiver, uint256 assets, uint256 shares
    );

    event Withdrawn(
        address indexed owner, address indexed receiver, uint256 assets, uint256 shares
    );

    event CollateralDeposited(address indexed depositor, address indexed receiver, uint256 assets);

    event CollateralWithdrawn(address indexed owner, address indexed receiver, uint256 assets);

    event Borrowed(
        address indexed borrower,
        address indexed receiver,
        uint256 requestedAssets,
        uint256 shares,
        uint256 borrowerDebtIncrease,
        uint256 aggregateDebtIncrease
    );

    event Repaid(
        address indexed payer,
        address indexed borrower,
        uint256 requestedAssets,
        uint256 actualRepaid,
        uint256 shares,
        uint256 aggregateDebtDecrease
    );

    event InterestAccrued(uint256 previousBorrowIndex, uint256 newBorrowIndex, uint256 elapsed);

    event BorrowRateUpdated(uint256 previousRate, uint256 newRate);

    constructor(
        address debtToken_,
        address collateralToken_,
        address riskEngine_,
        address interestRateModel_,
        address protocolConfig_
    ) {
        if (
            debtToken_ == address(0) || collateralToken_ == address(0) || riskEngine_ == address(0)
                || interestRateModel_ == address(0) || protocolConfig_ == address(0)
        ) {
            revert InvalidAddress();
        }

        if (
            debtToken_.code.length == 0 || collateralToken_.code.length == 0
                || riskEngine_.code.length == 0 || interestRateModel_.code.length == 0
                || protocolConfig_.code.length == 0
        ) {
            revert InvalidAddress();
        }

        RiskEngine riskEngineContract = RiskEngine(riskEngine_);

        if (
            riskEngineContract.debtAsset() != debtToken_
                || riskEngineContract.collateralAsset() != collateralToken_
        ) {
            revert InvalidAssetPair();
        }

        if (address(riskEngineContract.protocolConfig()) != protocolConfig_) {
            revert ConfigMismatch();
        }

        debtToken = IERC20(debtToken_);
        collateralToken = IERC20(collateralToken_);

        riskEngine = riskEngineContract;
        interestRateModel = IInterestRateModel(interestRateModel_);
        protocolConfig = IProtocolConfig(protocolConfig_);

        uint256 initialRate = interestRateModel.getBorrowRate(0);

        if (initialRate > MAX_BORROW_RATE) {
            revert InvalidBorrowRate();
        }

        currentBorrowRate = initialRate;
        lastAccrualTimestamp = block.timestamp;
    }

    /// @notice Aggregate debt rounded up from total borrow shares.
    function totalDebt() public view returns (uint256) {
        return LendingMath.debtFromShares(totalBorrowShares, borrowIndex);
    }

    /// @notice Recognized pool assets: accounted cash plus aggregate debt.
    /// @dev Unsolicited token transfers do not increase this value.
    function totalAssets() public view returns (uint256) {
        return accountedCash + totalDebt();
    }

    /// @notice Converts lender shares to assets, rounding down.
    function convertToAssets(uint256 shares) public view returns (uint256) {
        return LendingMath.mulDivDown(
            shares, totalAssets() + VIRTUAL_ASSETS, totalSupply + VIRTUAL_SHARES
        );
    }

    /// @notice Converts assets to lender shares, rounding down.
    function convertToShares(uint256 assets) public view returns (uint256) {
        return LendingMath.mulDivDown(
            assets, totalSupply + VIRTUAL_SHARES, totalAssets() + VIRTUAL_ASSETS
        );
    }

    /// @notice Supplies debt tokens and mints lender shares to receiver.
    /// @return shares The amount of lender shares minted.
    function supply(uint256 assets, address receiver)
        external
        nonReentrant
        returns (uint256 shares)
    {
        if (assets == 0) revert ZeroAmount();

        if (receiver == address(0) || receiver == address(this)) {
            revert InvalidReceiver();
        }

        _accrueInterest();

        uint256 assetsBefore = totalAssets();

        shares = LendingMath.mulDivDown(
            assets, totalSupply + VIRTUAL_SHARES, assetsBefore + VIRTUAL_ASSETS
        );

        if (shares == 0) revert ZeroShares();

        uint256 balanceBefore = debtToken.balanceOf(address(this));

        debtToken.safeTransferFrom(msg.sender, address(this), assets);

        uint256 balanceAfter = debtToken.balanceOf(address(this));

        if (balanceAfter < balanceBefore || balanceAfter - balanceBefore != assets) {
            revert UnsupportedTransferFee();
        }

        accountedCash += assets;
        totalSupply += shares;
        balanceOf[receiver] += shares;

        _updateBorrowRate();

        emit Supplied(msg.sender, receiver, assets, shares);
    }

    /// @notice Withdraws an exact amount of debt tokens by burning lender shares.
    /// @return shares The amount of lender shares burned.
    function withdraw(uint256 assets, address receiver, address owner)
        external
        nonReentrant
        returns (uint256 shares)
    {
        if (assets == 0) revert ZeroAmount();

        if (receiver == address(0) || receiver == address(this) || owner == address(0)) {
            revert InvalidReceiver();
        }

        _accrueInterest();

        if (assets > accountedCash) {
            revert InsufficientLiquidity();
        }

        shares = LendingMath.mulDivUp(
            assets, totalSupply + VIRTUAL_SHARES, totalAssets() + VIRTUAL_ASSETS
        );

        if (balanceOf[owner] < shares) {
            revert InsufficientShares();
        }

        // This version permits only the owner to withdraw their own shares.
        if (msg.sender != owner) {
            revert InvalidReceiver();
        }

        // Update internal accounting before the external token transfer.
        balanceOf[owner] -= shares;
        totalSupply -= shares;
        accountedCash -= assets;

        uint256 poolBalanceBefore = debtToken.balanceOf(address(this));
        uint256 receiverBalanceBefore = debtToken.balanceOf(receiver);

        debtToken.safeTransfer(receiver, assets);

        uint256 poolBalanceAfter = debtToken.balanceOf(address(this));
        uint256 receiverBalanceAfter = debtToken.balanceOf(receiver);

        if (
            poolBalanceBefore < poolBalanceAfter || poolBalanceBefore - poolBalanceAfter != assets
                || receiverBalanceAfter < receiverBalanceBefore
                || receiverBalanceAfter - receiverBalanceBefore != assets
        ) {
            revert UnsupportedTransferFee();
        }

        _updateBorrowRate();

        emit Withdrawn(owner, receiver, assets, shares);
    }

    /// @notice Deposits collateral for a receiver.
    /// @dev The received token amount must exactly match the requested amount.
    function depositCollateral(uint256 assets, address receiver) external nonReentrant {
        if (assets == 0) revert ZeroAmount();

        if (receiver == address(0) || receiver == address(this)) {
            revert InvalidReceiver();
        }

        uint256 balanceBefore = collateralToken.balanceOf(address(this));

        collateralToken.safeTransferFrom(msg.sender, address(this), assets);

        uint256 balanceAfter = collateralToken.balanceOf(address(this));

        if (balanceAfter < balanceBefore || balanceAfter - balanceBefore != assets) {
            revert UnsupportedTransferFee();
        }

        collateralBalance[receiver] += assets;

        emit CollateralDeposited(msg.sender, receiver, assets);
    }

    /// @notice Withdraws collateral if the remaining position satisfies the maximum LTV.
    /// @dev Only the collateral owner can withdraw their collateral.
    function withdrawCollateral(uint256 assets, address receiver, address owner)
        external
        nonReentrant
    {
        if (assets == 0) revert ZeroAmount();

        if (receiver == address(0) || receiver == address(this) || owner == address(0)) {
            revert InvalidReceiver();
        }

        if (msg.sender != owner) revert InvalidReceiver();

        _accrueInterest();

        uint256 currentCollateral = collateralBalance[owner];

        if (assets > currentCollateral) {
            revert InsufficientCollateral();
        }

        uint256 collateralAfterWithdrawal = currentCollateral - assets;

        uint256 currentDebt = LendingMath.debtFromShares(borrowShares[owner], borrowIndex);

        if (
            currentDebt != 0
                && !riskEngine.isWithdrawalAllowed(collateralAfterWithdrawal, currentDebt)
        ) {
            revert WithdrawalNotAllowed();
        }

        // Effects before interactions.
        collateralBalance[owner] = collateralAfterWithdrawal;

        uint256 poolBalanceBefore = collateralToken.balanceOf(address(this));
        uint256 receiverBalanceBefore = collateralToken.balanceOf(receiver);

        collateralToken.safeTransfer(receiver, assets);

        uint256 poolBalanceAfter = collateralToken.balanceOf(address(this));
        uint256 receiverBalanceAfter = collateralToken.balanceOf(receiver);

        if (
            poolBalanceBefore < poolBalanceAfter || poolBalanceBefore - poolBalanceAfter != assets
                || receiverBalanceAfter < receiverBalanceBefore
                || receiverBalanceAfter - receiverBalanceBefore != assets
        ) {
            revert UnsupportedTransferFee();
        }

        emit CollateralWithdrawn(owner, receiver, assets);
    }

    /// @notice Borrows debt tokens against the caller's deposited collateral.
    /// @dev Borrower debt and aggregate debt increases are calculated independently.
    function borrow(uint256 assets, address receiver)
        external
        nonReentrant
        returns (uint256 shares)
    {
        if (assets == 0) revert ZeroAmount();

        if (receiver == address(0) || receiver == address(this)) {
            revert InvalidReceiver();
        }

        _accrueInterest();

        if (assets > accountedCash) {
            revert InsufficientLiquidity();
        }

        BorrowCalculation memory calculation = _calculateBorrow(msg.sender, assets);

        if (!riskEngine.isBorrowAllowed(
                collateralBalance[msg.sender], calculation.borrowerDebtAfter
            )) {
            revert BorrowNotAllowed();
        }

        // Effects before the external token transfer.
        shares = calculation.shares;
        borrowShares[msg.sender] += shares;
        totalBorrowShares += shares;
        accountedCash -= assets;

        _transferExact(debtToken, receiver, assets);

        _updateBorrowRate();

        emit Borrowed(
            msg.sender,
            receiver,
            assets,
            shares,
            calculation.borrowerDebtIncrease,
            calculation.aggregateDebtIncrease
        );
    }

    /// @notice Repays all or part of a borrower's debt.
    /// @dev Any account may repay on behalf of a borrower.
    ///      The requested assets are a maximum repayment limit.
    function repay(uint256 assets, address borrower)
        external
        nonReentrant
        returns (uint256 shares, uint256 actualRepaid)
    {
        if (assets == 0) revert ZeroAmount();

        if (borrower == address(0)) {
            revert InvalidReceiver();
        }

        _accrueInterest();

        RepaymentCalculation memory calculation = _calculateRepayment(borrower, assets);

        // Effects before the external token transfer.
        borrowShares[borrower] = calculation.borrowerSharesAfter;
        totalBorrowShares = calculation.aggregateSharesAfter;
        accountedCash += calculation.actualRepaid;

        uint256 poolBalanceBefore = debtToken.balanceOf(address(this));

        debtToken.safeTransferFrom(msg.sender, address(this), calculation.actualRepaid);

        uint256 poolBalanceAfter = debtToken.balanceOf(address(this));

        if (
            poolBalanceAfter < poolBalanceBefore
                || poolBalanceAfter - poolBalanceBefore != calculation.actualRepaid
        ) {
            revert UnsupportedTransferFee();
        }

        _updateBorrowRate();

        emit Repaid(
            msg.sender,
            borrower,
            assets,
            calculation.actualRepaid,
            calculation.shares,
            calculation.aggregateDebtDecrease
        );

        return (calculation.shares, calculation.actualRepaid);
    }

    /// @dev Calculates repayment shares and the resulting accounting changes.
    ///      Borrower and aggregate debt are rounded independently.
    function _calculateRepayment(address borrower, uint256 assets)
        internal
        view
        returns (RepaymentCalculation memory calculation)
    {
        uint256 borrowerSharesBefore = borrowShares[borrower];

        if (borrowerSharesBefore == 0) {
            revert NoDebt();
        }

        uint256 borrowerDebtBefore = LendingMath.debtFromShares(borrowerSharesBefore, borrowIndex);

        if (assets >= borrowerDebtBefore) {
            calculation.shares = borrowerSharesBefore;
        } else {
            calculation.shares = LendingMath.mulDivDown(assets, RAY, borrowIndex);

            if (calculation.shares == 0) {
                revert ZeroShares();
            }
        }

        calculation.borrowerSharesAfter = borrowerSharesBefore - calculation.shares;

        uint256 borrowerDebtAfter =
            LendingMath.debtFromShares(calculation.borrowerSharesAfter, borrowIndex);

        calculation.actualRepaid = borrowerDebtBefore - borrowerDebtAfter;

        calculation.aggregateSharesAfter = totalBorrowShares - calculation.shares;

        uint256 aggregateDebtBefore = LendingMath.debtFromShares(totalBorrowShares, borrowIndex);

        uint256 aggregateDebtAfter =
            LendingMath.debtFromShares(calculation.aggregateSharesAfter, borrowIndex);

        calculation.aggregateDebtDecrease = aggregateDebtBefore - aggregateDebtAfter;
    }

    /// @dev Calculates borrower and aggregate debt changes independently.
    function _calculateBorrow(address borrower, uint256 assets)
        internal
        view
        returns (BorrowCalculation memory calculation)
    {
        uint256 borrowerSharesBefore = borrowShares[borrower];
        uint256 aggregateSharesBefore = totalBorrowShares;

        uint256 borrowerDebtBefore = LendingMath.debtFromShares(borrowerSharesBefore, borrowIndex);

        uint256 aggregateDebtBefore = LendingMath.debtFromShares(aggregateSharesBefore, borrowIndex);

        calculation.shares = LendingMath.sharesForDebt(assets, borrowIndex);

        uint256 borrowerDebtAfter =
            LendingMath.debtFromShares(borrowerSharesBefore + calculation.shares, borrowIndex);

        uint256 aggregateDebtAfter =
            LendingMath.debtFromShares(aggregateSharesBefore + calculation.shares, borrowIndex);

        calculation.borrowerDebtAfter = borrowerDebtAfter;
        calculation.borrowerDebtIncrease = borrowerDebtAfter - borrowerDebtBefore;
        calculation.aggregateDebtIncrease = aggregateDebtAfter - aggregateDebtBefore;
    }

    /// @notice Accrues interest using the previously stored borrowing rate.
    /// @dev The next rate is calculated only after the accrual.
    function accrueInterest() external nonReentrant {
        _accrueInterest();
        _updateBorrowRate();
    }

    /// @dev Transfers an exact token amount and rejects fee-on-transfer behavior.
    function _transferExact(IERC20 token, address receiver, uint256 assets) internal {
        uint256 poolBalanceBefore = token.balanceOf(address(this));
        uint256 receiverBalanceBefore = token.balanceOf(receiver);

        token.safeTransfer(receiver, assets);

        uint256 poolBalanceAfter = token.balanceOf(address(this));
        uint256 receiverBalanceAfter = token.balanceOf(receiver);

        if (
            poolBalanceBefore < poolBalanceAfter || poolBalanceBefore - poolBalanceAfter != assets
                || receiverBalanceAfter < receiverBalanceBefore
                || receiverBalanceAfter - receiverBalanceBefore != assets
        ) {
            revert UnsupportedTransferFee();
        }
    }

    /// @dev Accrues simple interest on the borrow index.
    ///      No index growth occurs when there are no outstanding borrow shares.
    function _accrueInterest() internal {
        uint256 elapsed = block.timestamp - lastAccrualTimestamp;

        if (elapsed == 0) {
            return;
        }

        // With no outstanding debt, only advance the accrual timestamp.
        if (totalBorrowShares == 0) {
            lastAccrualTimestamp = block.timestamp;
            return;
        }

        uint256 previousIndex = borrowIndex;

        uint256 scaledRate = LendingMath.mulDivDown(borrowIndex, currentBorrowRate, WAD);

        uint256 indexIncrease = LendingMath.mulDivDown(scaledRate, elapsed, SECONDS_PER_YEAR);

        borrowIndex = previousIndex + indexIncrease;
        lastAccrualTimestamp = block.timestamp;

        emit InterestAccrued(previousIndex, borrowIndex, elapsed);
    }

    /// @dev Calculates and stores the rate for the next accrual period.
    function _updateBorrowRate() internal {
        uint256 assets = totalAssets();
        uint256 utilizationWad = LendingMath.utilization(totalDebt(), assets);

        uint256 previousRate = currentBorrowRate;
        uint256 newRate = interestRateModel.getBorrowRate(utilizationWad);

        if (newRate > MAX_BORROW_RATE) {
            revert InvalidBorrowRate();
        }

        currentBorrowRate = newRate;

        emit BorrowRateUpdated(previousRate, newRate);
    }
}
