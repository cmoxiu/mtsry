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
 * =================== FrxUSDCustodianWithReceiver ====================
 * ====================================================================
 * FrxUSD Custodian contract for the Frax protocol to custody tokens at a 1-1 ratio
 * Frax Finance: https://github.com/FraxFinance
 */

import { FrxUSDCustodian, IERC20 } from "src/deps/FrxUSDCustodian.sol";
import { FrxUSDCustodianUsdc } from "src/deps/FrxUSDCustodianUsdc.sol";

contract FrxUSDCustodianWithReceiver is FrxUSDCustodian {
  address constant USDC_CUSTODIAN_MAINNET = 0x4F95C5bA0C7c69FB2f9340E190cCeE890B3bd87c;
  address constant USDC_MAINNET = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
  address constant ON_RECEIPT_PRIMARY_ORDER_ADDRESS = 0x63a8bb98D70d0aC73460d22b6756528a087ecBf8;

  constructor(address _frxUSD, address _custodianTkn) FrxUSDCustodian(_frxUSD, _custodianTkn) {}

  function onERC721Received(
    address operator,
    address from,
    uint256 tokenId,
    bytes calldata data
  ) external pure returns (bytes4) {
    return FrxUSDCustodianWithReceiver.onERC721Received.selector;
  }

  /// @notice Function to send usdc in this contract to the Wisdom tree on `On Receipt` address
  /// @param amountUsdc The amount of USDC to subscribe
  /// @dev Assumes required USDC is already present in this contract
  /// @dev Assumes WTGXX will be minted to the whitelisted address who sends usdc to the
  ///      `onReceiptPrimaryOrderAddress`
  function shuffleToWtgxx(uint256 amountUsdc) external {
    if (msg.sender != USDC_CUSTODIAN_MAINNET) revert OnlyUsdcCustodian();
    IERC20 USDC = IERC20(USDC_MAINNET);
    USDC.transfer(ON_RECEIPT_PRIMARY_ORDER_ADDRESS, amountUsdc);
    emit UsdcShuffledToWtgxxAsync(amountUsdc);
  }

  /// @notice Function to async redeem WTGXX for USDC and have the USDC sent to the USDC Custodian
  /// @param wtgxxToRedeem The amount of WTGXX we want to redeem for USDC
  function redeemForUsdcAsync(uint256 wtgxxToRedeem) public {
    if (!isApprovedOperator[msg.sender]) revert NotOperator();
    custodianTkn.transfer(USDC_CUSTODIAN_MAINNET, wtgxxToRedeem);
    FrxUSDCustodianUsdc(USDC_CUSTODIAN_MAINNET).redeemWtgxx(wtgxxToRedeem);
    emit WTGXXRedeemedForUsdc(wtgxxToRedeem);
  }

  /// @notice Overriden function not to be used in child
  function shuffleToRwa(uint256, uint256, uint8) public override {
    revert NotImplemented();
  }

  /// @notice Overriden function not to be used in child
  function shuffleToRwa(uint256, uint256) external override {
    revert NotImplemented();
  }

  /// @notice Event emitted when usdc is sucessfully used to subscribe to wtgxx
  event UsdcShuffledToWtgxxAsync(uint256 amountUsdcSent);

  /// @notice Error Emitted when the `shuffleToWtgxx` caller is not approved
  error OnlyUsdcCustodian();

  /// @notice Error Emitted when calling function not intended for this instance
  error NotImplemented();

  event WTGXXRedeemedForUsdc(uint256 wtgxxAmount);
}
