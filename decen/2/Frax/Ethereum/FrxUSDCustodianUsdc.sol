// SPDX-License-Identifier: MIT
// @version 0.2.8
pragma solidity >=0.8.0;
/**
 * ====================================================================
 * |     ______                   _______                             |
 * |    / _____________ __  __   / ____(_____  ____ _____  ________   |
 * |   / /_  / ___/ __ `| |/_/  / /_  / / __ \/ __ `/ __ \/ ___/ _ \  |
 * |  / __/ / /  / /_/ _>  <   / __/ / / / / / /_/ / / / / /__/  __/  |
 * | /_/   /_/   \__,_/_/|_|  /_/   /_/_/ /_/\__,_/_/ /_/\___/\___/   |
 * |                                                                  |
 * ====================================================================
 * ========================= FrxUSDCustodian ==========================
 * ====================================================================
 * FrxUSD Custodian contract for the Frax protocol to custody tokens at a 1-1 ratio
 * Frax Finance: https://github.com/FraxFinance
 */
import { FrxUSDCustodian, IERC20 } from "src/deps/FrxUSDCustodian.sol";

contract FrxUSDCustodianUsdc is FrxUSDCustodian {
  address public constant WTGXX_CUSTODIAN_MAINNET = 0x860Cc723935FC9A15fF8b1A94237a711DFeF7857;
  address public constant WTGXX_MAINNET = 0x1feCF3d9d4Fee7f2c02917A66028a48C6706c179;
  address public constant ON_RECEIPT_PRIMARY_ORDER_ADDRESS = 0x63a8bb98D70d0aC73460d22b6756528a087ecBf8;

  constructor(address _frxUSD, address _custodianTkn) FrxUSDCustodian(_frxUSD, _custodianTkn) {}

  /// @notice Hook needed to receive WTGXX
  function onERC721Received(
    address operator,
    address from,
    uint256 tokenId,
    bytes calldata data
  ) external pure returns (bytes4) {
    return FrxUSDCustodianUsdc.onERC721Received.selector;
  }

  /// @notice Function to faciliate the redemption of WTGXX to USDC
  /// @param amountWtgxx The amount of wtgxx RWA to redeem for USDC
  /// @dev Assumes required WTGXX is already present in this contract
  /// @dev Wisdom tree enforces that sender of asset is recipient of USDC hence this call
  /// @dev only callable by WTGXX custodian contract in `redeemForUsdcAsync`
  function redeemWtgxx(uint256 amountWtgxx) public {
    if (msg.sender != WTGXX_CUSTODIAN_MAINNET) revert OnlyWTGXXCustodian();
    IERC20 wtgxx = IERC20(WTGXX_MAINNET);
    wtgxx.transfer(ON_RECEIPT_PRIMARY_ORDER_ADDRESS, amountWtgxx);
    emit WtgxxRedemptionAsync(amountWtgxx);
  }

  /// @notice When msg.sender is not WTGXX custodian address
  error OnlyWTGXXCustodian();

  /// @notice Event Emitted on redemption
  event WtgxxRedemptionAsync(uint256 wtgxxAmountSent);
}
