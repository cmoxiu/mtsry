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
// ======================= ERC4626RedeemUSTB ==========================
// ====================================================================

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { ERC4626Redeem, IERC4626 } from "./ERC4626Redeem.sol";
import { IUSTBRedeemer } from "./IUSTBRedeemer.sol";

contract ERC4626RedeemUSTB is ERC4626Redeem {
  constructor(
    address _frxUSD,
    address _asset,
    address _rwa,
    address _rwaCustodian,
    address _rwaRedeemer,
    address _rwaLiquidity
  ) ERC4626Redeem(_frxUSD, _asset, _rwa, _rwaCustodian, _rwaRedeemer, _rwaLiquidity) {}

  /// @notice Function to redeem via RWA redemption contract
  function _redeem(uint256 rwaAmount) internal override {
    IERC20(rwa).approve(rwaRedeemer, rwaAmount);
    IUSTBRedeemer(rwaRedeemer).redeem(rwaAmount);
  }

  /// @notice Total amount of underlying asset available
  /// @dev See {IERC4626-totalAssets}
  function totalAssets() public view override returns (uint256 _totalAssets) {
    uint256 rwaBalance = IERC4626(rwaCustodian).totalAssets();
    (uint256 rwaCapacity, ) = IUSTBRedeemer(rwaRedeemer).maxUstbRedemptionAmount();
    uint max = rwaCapacity < rwaBalance ? rwaCapacity : rwaBalance;
    return _solveAssetsOutForRWAIn(max);
  }

  /// @notice Solves for the amount of RWA needed for a given asset amount
  /// @param assetOut Amount of asset we want to get out
  /// @return rwaNeeded The amount of RWA needed to be redeemed to receive `assetOut`
  function _solveRWAInForAssetOut(uint256 assetOut) internal view override returns (uint256 rwaNeeded) {
    (rwaNeeded, ) = IUSTBRedeemer(rwaRedeemer).calculateUstbIn(assetOut);
  }

  /// @notice Solves for the amount of AssetOut corresponding to a given RWA amount
  /// @param rwaIn The amount of RWA that we want to redeem
  /// @return assetsOut The amount of assets we hope to get out
  function _solveAssetsOutForRWAIn(uint256 rwaIn) internal view override returns (uint256 assetsOut) {
    (assetsOut, ) = IUSTBRedeemer(rwaRedeemer).calculateUsdcOut(rwaIn);
  }
}
