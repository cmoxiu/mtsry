// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.19;

// ====================================================================
// |     ______                   _______                             |
// |    / _____________ __  __   / ____(_____  ____ _____  ________   |
// |   / /_  / ___/ __ `| |/_/  / /_  / / __ \/ __ `/ __ \/ ___/ _ \  |
// |  / __/ / /  / /_/ _>  <   / __/ / / / / / /_/ / / / / /__/  __/  |
// | /_/   /_/   \__,_/_/|_|  /_/   /_/_/ /_/\__,_/_/ /_/\___/\___/   |
// |                                                                  |
// ====================================================================
// ========================= ERC4626Redeem ============================
// ====================================================================

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { IERC20Metadata } from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { IERC4626 } from "@openzeppelin/contracts/interfaces/IERC4626.sol";

abstract contract ERC4626Redeem {
  using SafeERC20 for IERC20;

  address public immutable asset;
  address public immutable frxUSD;
  address public immutable rwa;
  address public immutable rwaCustodian;
  address public immutable rwaRedeemer;
  address public immutable rwaLiquidity;
  uint256 public immutable ASSET_SCALE;
  uint256 public immutable RWA_SCALE;

  constructor(
    address _frxUSD,
    address _asset,
    address _rwa,
    address _rwaCustodian,
    address _rwaRedeemer,
    address _rwaLiquidity
  ) {
    frxUSD = _frxUSD;
    asset = _asset;
    rwa = _rwa;
    rwaCustodian = _rwaCustodian;
    rwaRedeemer = _rwaRedeemer;
    rwaLiquidity = _rwaLiquidity;

    RWA_SCALE = 10 ** IERC20Metadata(_rwa).decimals();
    ASSET_SCALE = 10 ** IERC20Metadata(_asset).decimals();
  }

  /*
    <*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*>
    <*>                         CORE                         <*>
    <*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*>
    */

  /// @notice Redeem a specified amount of shares for the underlying tokens. Make sure to approve _owner's shares to this contract first.
  /// @param _sharesIn Number of shares to redeem
  /// @param _receiver Recipient of the underlying asset tokens
  /// @param _owner Owner of the shares being redeemed. Must be msg.sender.
  /// @return _assetsOut Amount of underlying tokens out
  /// @dev See {IERC4626-redeem}. Leaving _owner param for ABI compatibility
  function redeem(uint256 _sharesIn, address _receiver, address _owner) external virtual returns (uint256 _assetsOut) {
    if (_owner != msg.sender) revert TokenOwnerShouldBeSender();
    IERC20(frxUSD).safeTransferFrom(_owner, address(this), _sharesIn);
    IERC20(frxUSD).approve(rwaCustodian, _sharesIn);
    uint256 rwaAmount = IERC4626(rwaCustodian).redeem(_sharesIn, address(this), address(this));
    IERC20(rwa).approve(rwaRedeemer, rwaAmount);
    _redeem(rwaAmount);
    _assetsOut = IERC20(asset).balanceOf(address(this));
    IERC20(asset).safeTransfer(_receiver, _assetsOut);
  }

  /// @notice Withdraw a specified amount of underlying tokens. Make sure to approve _owner's shares to this contract first
  /// @param _assetsOut Amount of asset tokens you want to withdraw
  /// @param _receiver Recipient of the asset tokens
  /// @param _owner Owner of the shares. Must be msg.sender
  /// @return _sharesIn Amount of shares used for the withdrawal
  /// @dev See {IERC4626-withdraw}. Leaving _owner param for ABI compatibility
  function withdraw(
    uint256 _assetsOut,
    address _receiver,
    address _owner
  ) external virtual returns (uint256 _sharesIn) {
    if (_owner != msg.sender) revert TokenOwnerShouldBeSender();
    uint256 rwaAmount = _solveRWAInForAssetOut(_assetsOut);
    _sharesIn = _previewRWAWithdraw(rwaAmount, true);
    IERC20(frxUSD).safeTransferFrom(_owner, address(this), _sharesIn);
    IERC20(frxUSD).approve(rwaCustodian, _sharesIn);
    IERC4626(rwaCustodian).withdraw(rwaAmount, address(this), address(this));
    IERC20(rwa).approve(rwaRedeemer, rwaAmount);
    _redeem(rwaAmount);
    uint256 assetsOut = IERC20(asset).balanceOf(address(this));
    IERC20(asset).safeTransfer(_receiver, assetsOut);
  }

  /*
    <*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*>
    <*>                     Virtual Functions                <*>
    <*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*>
    */

  /// @dev Must be overriden in child
  function _redeem(uint256 rwaAmount) internal virtual;

  /// @dev Recommended to override with the custom logic for on chain liquidity contract
  ///      assumes 1:1 and conditionally rounds up, if not overriden in child
  /// @param assetOut The amount of asset out we want to receive
  /// @param rwaNeeded The amount of RWA needed to get the amount out
  function _solveRWAInForAssetOut(uint256 assetOut) internal view virtual returns (uint256 rwaNeeded) {
    rwaNeeded = (assetOut * RWA_SCALE) / ASSET_SCALE;
    if (rwaNeeded * ASSET_SCALE < (assetOut * RWA_SCALE)) rwaNeeded += 1;
  }

  /// @dev Recommended to override with the custom logic for on chain liquidity contract
  ///      assumes 1:1 and rounds down, if not overriden in child
  /// @param rwaIn The amount of RWA to redeem
  /// @return assetOut The amount of asset received via the redemption contract
  function _solveAssetsOutForRWAIn(uint256 rwaIn) internal view virtual returns (uint256 assetOut) {
    return (rwaIn * ASSET_SCALE) / RWA_SCALE;
  }

  /// @notice Total amount of underlying asset available
  /// @dev See {IERC4626-totalAssets}
  function totalAssets() public view virtual returns (uint256 _totalAssets) {
    uint256 rwaBalance = IERC4626(rwaCustodian).totalAssets() - 1;
    uint256 maxRedeemFromRWA = (IERC4626(rwaCustodian).convertToShares(rwaBalance) * ASSET_SCALE) / 1e18;
    uint256 liquidityBalance = IERC20(asset).balanceOf(rwaLiquidity);
    _totalAssets = liquidityBalance < maxRedeemFromRWA ? liquidityBalance : maxRedeemFromRWA;
  }

  /*
    <*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*>
    <*>                     Internal Helpers             <*>
    <*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*>
    */

  // Conditional helper functions for adversarial rounding
  function _previewRWAWithdraw(uint rwaAmount, bool roundInputUp) internal view returns (uint256 shares) {
    if (roundInputUp) rwaAmount += 1;
    shares = IERC4626(rwaCustodian).previewWithdraw(rwaAmount);
  }

  // Conditional helper functions for adversarial rounding
  function _previewRWARedeem(uint sharesAmount, bool roundOutputDown) internal view returns (uint256 rwaAmount) {
    rwaAmount = IERC4626(rwaCustodian).previewRedeem(sharesAmount);
    if (roundOutputDown) rwaAmount -= 1;
  }

  // Internal preview Redeem, used when solving for `maxWithdraw`
  function _previewRedeem(uint256 shares, bool roundOutputDown) internal view returns (uint256 assets) {
    uint rwaOut = _previewRWARedeem(shares, roundOutputDown);
    assets = _solveAssetsOutForRWAIn(rwaOut);
  }

  /*
    <*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*>
    <*>                 Public view functions                 <*>
    <*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*>
    */

  /// The address of the token represented internally as `share`
  /// can intuitively be though of as the asset to redeem
  function share() external view returns (address) {
    return frxUSD;
  }

  /// @notice Returns the maximum amount of shares that can be redeemed from the owner balance in the contract, through a redeem call. Includes fee.
  /// @param _owner The address to check
  /// @return _maxSharesIn The maximum amount of shares that can be redeemed
  function maxRedeem(address _owner) external view returns (uint256 _maxSharesIn) {
    uint256 _frxUSDBalance = IERC20(frxUSD).balanceOf(_owner);
    uint256 _totalAssets = totalAssets();
    uint256 _totalShares = previewWithdraw(_totalAssets);
    return (_frxUSDBalance > _totalShares) ? _totalShares : _frxUSDBalance;
  }

  /// @notice Returns the maximum amount of the underlying asset that can be withdrawn from the owner balance in the contract, through a withdraw call. Includes fee.
  /// @param _owner The address to check
  /// @return _maxAssetsOut The maximum amount of underlying asset that can be withdrawn
  function maxWithdraw(address _owner) external view returns (uint256 _maxAssetsOut) {
    uint256 _frxUSDBalance = IERC20(frxUSD).balanceOf(_owner);
    uint256 assetsForfrxUSD = _frxUSDBalance > 0 ? _previewRedeem(_frxUSDBalance, true) : 0;
    uint256 _totalAssets = totalAssets();
    return (assetsForfrxUSD > _totalAssets) ? _totalAssets : assetsForfrxUSD;
  }

  /// @notice Allows an on-chain or off-chain user to simulate the effects of their withdrawal at the current block, given current on-chain conditions.
  /// @param _assetsOut Amount of underlying tokens you want to get back
  /// @return _sharesIn Amount of shares needed
  /// @dev See {IERC4626-previewWithdraw}
  function previewWithdraw(uint256 _assetsOut) public view returns (uint256 _sharesIn) {
    uint256 rwaAmount = _solveRWAInForAssetOut(_assetsOut);
    return _previewRWAWithdraw(rwaAmount, true);
  }

  /// @notice Allows an on-chain or off-chain user to simulate the effects of their redeemption at the current block, given current on-chain conditions.
  /// @param _sharesIn Amount of shares you want to redeem
  /// @return _assetsOut Amount of output asset expected
  /// @dev See {IERC4626-previewRedeem}
  function previewRedeem(uint256 _sharesIn) public view returns (uint256 _assetsOut) {
    return _previewRedeem(_sharesIn, false);
  }

  /*
    <*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*>
    <*>       Reversions for 4626 standard deviation         <*>
    <*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*>
    */

  // The following functions are not implemented for this redeem-only vault
  function maxDeposit(address) external pure returns (uint256) {
    revert NotImplemented();
  }

  function previewDeposit(uint256) external pure returns (uint256) {
    revert NotImplemented();
  }

  function deposit(uint256, address) external pure returns (uint256) {
    revert NotImplemented();
  }

  function maxMint(address) external pure returns (uint256) {
    revert NotImplemented();
  }

  function previewMint(uint256) external pure returns (uint256) {
    revert NotImplemented();
  }

  function mint(uint256, address) external pure returns (uint256) {
    revert NotImplemented();
  }

  function convertToAssets(uint256) external pure returns (uint256) {
    revert NotImplemented();
  }

  function converToShares(uint256) external pure returns (uint256) {
    revert NotImplemented();
  }

  /*
    <*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*>
    <*>                        Errors                        <*>
    <*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*><*>
    */
  error NotImplemented();
  error NotEnoughAssets();
  error TokenOwnerShouldBeSender();
}
