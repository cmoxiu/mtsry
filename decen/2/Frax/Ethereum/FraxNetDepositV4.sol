// SPDX-License-Identifier: AGPL-3.0-only
pragma solidity ^0.8.21;

// ====================================================================
// |     ______                   _______                             |
// |    / _____________ __  __   / ____(_____  ____ _____  ________   |
// |   / /_  / ___/ __ `| |/_/  / /_  / / __ \/ __ `/ __ \/ ___/ _ \  |
// |  / __/ / /  / /_/ _>  <   / __/ / / / / / /_/ / / / / /__/  __/  |
// | /_/   /_/   \__,_/_/|_|  /_/   /_/_/ /_/\__,_/_/ /_/\___/\___/   |
// |                                                                  |
// ====================================================================
// ======================= FraxNetDeposit =============================
// ====================================================================
// Frax Finance: https://github.com/FraxFinance

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import { IFrxUSDCustodian } from "src/interfaces/IFrxUSDCustodian.sol";
import { IRemoteHop } from "src/interfaces/IRemoteHop.sol";
import { IFraxNetDepositFactory } from "src/interfaces/IFraxNetDepositFactory.sol";
import { IFrxUSDCustodian } from "src/interfaces/IFrxUSDCustodian.sol";
import { IRWAUSDCRedeemer } from "src/interfaces/IRWAUSDCRedeemer.sol";
import { ITokenMessenger } from "src/interfaces/ITokenMessenger.sol";
import { IBrandedFactory } from "src/BrandedStablecoin/interfaces/IBrandedFactory.sol";
import { IRouter } from "src/BrandedStablecoin/interfaces/IRouter.sol";
import { IBrandedCustodian } from "src/BrandedStablecoin/interfaces/IBrandedCustodian.sol";
import { IL1USDCGateway } from "src/interfaces/IL1USDCGateway.sol";
import { IStargatePoolUSDC } from "src/interfaces/IStargatePoolUsdc.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/**
 * @title FraxNetDeposit
 * @notice Facilitates deposits of USDC to mint frxUSD and send it to a target address
 * across different chains via LayerZero OFT (Omnichain Fungible Token) mechanism
 * @dev This contract serves as an interface between USDC deposits and cross-chain frxUSD transfers
 */
contract FraxNetDepositV4 {
  // ========== Initialization ==========

  /// @notice variable indicating whether the contract was initialized or not
  bool public wasInitialized;

  // ========== Token Addresses ==========

  /// @notice The frxUSD stablecoin token address
  IERC20 public constant frxUSD = IERC20(0xCAcd6fd266aF91b8AeD52aCCc382b4e165586E29);

  /// @notice The USDC stablecoin token address
  IERC20 public constant USDC = IERC20(0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48);

  /// @notice The LayerZero OFT (Omnichain Fungible Token) address for frxUSD
  address public constant oft = 0x566a6442A5A6e9895B9dCA97cC7879D632c6e4B0;

  /// @notice StargatePoolUSDC - used for Somnia EID = 30380
  address public constant STARGATE_USDCE_POOL = 0xc026395860Db2d07ee33e05fE50ed7bD583189C7;

  /// @notice Address of the factory contract that deployed this contract
  /// @dev Used for access control in admin functions
  IFraxNetDepositFactory public immutable factory;

  // ========== Cross-Chain Parameters ==========

  /// @notice The target chain's endpoint ID in the LayerZero network
  uint32 public targetEid;

  /// @notice The recipient address on the target chain (in bytes32 format)
  bytes32 public targetAddress;

  /// @notice The ATA of the associated target Address (in bytes32 format)
  bytes32 public targetUsdcAtaAddress;

  // ============= Branded Asset Parameters ============

  /// @notice The Asset Associated with this fraxnet account
  address internal _asset;

  /// @notice The CrosschainRouter associated with this fraxnet account
  address public router;

  /// @notice The custodian associated with this fraxnet account
  address public custodian;

  // ========== Custom Errors ==========

  /// @notice Thrown when a non-authorized address attempts a restricted operation
  error Forbidden();

  /// @notice Thrown when there are insufficient token funds for an operation
  error InsufficientBalance();

  /// @notice Thrown when a native token refund fails
  error RefundFailed();

  /// @notice Thrown when a CCTP Domain does not exist for a given L0 EID
  error CCTPNotConfiguredForThisChain();

  /// @notice Thrown when contract is reinitialized
  error AlreadyInitialized();

  /// @notice Thrown when EID is set to Solana but ATA account not specified
  error AtaAccountNotInitialized();

  /// @notice Thrown when there is not enough USDC to service, even with aggregation
  error SizeTooLarge();

  /// @notice Thrown when factory has paused processing
  error Paused();

  /// @notice Thrown when trying to deploy for a siloed custodian
  error NoAllowedForSiloed();

  /**
   * @notice Enables the contract to receive ETH
   * @dev Required for handling gas fees for cross-chain operations
   */
  receive() external payable {}

  /**
   * @notice Emitted when a USDC deposit is processed and frxUSD is sent
   * @param targetEid     The LayerZero endpoint ID of the destination chain
   * @param targetAddress The recipient address on the target chain (in bytes32 format)
   * @param amount        The amount of USDC processed
   * @param frxUSDOut     The amount of frxUSD sent
   */
  event ProcessedDeposit(uint32 indexed targetEid, bytes32 indexed targetAddress, uint256 amount, uint256 frxUSDOut);

  /**
   * @notice Emitted when a USDC deposit is processed and frxUSD is sent
   * @param targetEid     The LayerZero endpoint ID of the destination chain
   * @param targetAddress The recipient address on the target chain (in bytes32 format)
   * @param frxUSDIn      The amount of frxUsd redeemed
   * @param usdcOut       The amount of USDC processed
   */
  event ProcessedRedemption(uint32 indexed targetEid, bytes32 indexed targetAddress, uint256 frxUSDIn, uint256 usdcOut);

  /**
   * @notice Initializes the contract with the factory address
   * @param _factory The address of the factory, needed if used for an upgrade
   * @dev The factory address is set to the address that deployed this contract
   */
  constructor(address _factory) {
    factory = IFraxNetDepositFactory(_factory);
    wasInitialized = true;
  }

  /**
   * @notice Sets the target chain ID and recipient address
   * @dev Can only be called by the factory that deployed this contract
   * @param _targetEid     The LayerZero endpoint ID of the destination chain
   * @param _targetAddress The recipient address on the target chain (in bytes32 format)
   * @param _targetUsdcAtaAddress The ATA for USDC on solana if `_targetEid` is set to solana
   */
  function initialize(uint32 _targetEid, bytes32 _targetAddress, bytes32 _targetUsdcAtaAddress) external {
    initialize(address(0), _targetEid, _targetAddress, _targetUsdcAtaAddress);
  }

  /**
   * @notice Sets the target chain ID and recipient address
   * @dev Can only be called by the factory that deployed this contract
   * @param _targetAsset          The asset associated with this fraxnet deposit account
   * @param _targetEid            The LayerZero endpoint ID of the destination chain
   * @param _targetAddress        The recipient address on the target chain (in bytes32 format)
   * @param _targetUsdcAtaAddress The ATA for USDC on solana if `_targetEid` is set to solana
   */
  function initialize(
    address _targetAsset,
    uint32 _targetEid,
    bytes32 _targetAddress,
    bytes32 _targetUsdcAtaAddress
  ) public {
    if (msg.sender != address(factory)) revert Forbidden();
    if (wasInitialized) revert AlreadyInitialized();
    if (_targetEid == 30168 && _targetUsdcAtaAddress == bytes32(0)) revert AtaAccountNotInitialized();
    wasInitialized = true;
    targetEid = _targetEid;
    targetAddress = _targetAddress;
    targetUsdcAtaAddress = _targetUsdcAtaAddress;

    if (_targetAsset != address(0)) {
      _asset = _targetAsset;
      (address custodian_, address router_, address siloedCustodian) = factory.brandFactory().brandedTokenToUtils(
        _targetAsset
      );
      if (siloedCustodian != address(0)) {
        revert NoAllowedForSiloed();
      } else {
        custodian = custodian_;
      }
      router = router_;
    }
  }

  /**
   * @notice Processes USDC deposits, mints frxUSD, and sends it to the target address
   * @dev Requires USDC to be transferred to this contract
   * @param amount The amount of USDC to process
   * @return frxUSDOut The amount of frxUSD minted and sent via this function call
   */
  function processDeposit(uint256 amount) external payable returns (uint256 frxUSDOut) {
    if (factory.isPaused()) revert Paused();

    // Enforce the L0 adapters can handle - soon to be removed
    if (amount > 1_000_000e6) revert SizeTooLarge();

    // Verify sufficient USDC balance
    if (USDC.balanceOf(address(this)) < amount) revert InsufficientBalance();

    // Get the custodian and remote hop contract from the factory
    (IFrxUSDCustodian frxUSDCustodian, IRemoteHop remoteHop) = factory.getCustodianAndHop();

    // Approve and deposit USDC to mint frxUSD
    USDC.approve(address(frxUSDCustodian), amount);
    frxUSDOut = frxUSDCustodian.deposit(amount, address(this));
    if (_asset == address(0)) {
      // Handle frxUSD transfer based on destination chain
      if (targetEid == 30_101) {
        // Ethereum mainnet
        // Direct transfer if target is on the same chain (Ethereum)
        frxUSD.transfer(address(uint160(uint256(targetAddress))), frxUSDOut);
      } else {
        // Cross-chain transfer for other chains using LayerZero
        frxUSD.approve(address(remoteHop), frxUSDOut);
        remoteHop.sendOFT{ value: msg.value }(oft, targetEid, targetAddress, frxUSDOut);
      }
    } else {
      if (targetEid == 30_101) {
        frxUSDOut = _mintAsset(_asset, frxUSDOut);
      } else {
        frxUSDOut = _mintAndSend(_asset, frxUSDOut);
      }
    }
    // Return unused ETH (for gas) back to the sender
    _refundExcess();

    emit ProcessedDeposit(targetEid, targetAddress, amount, frxUSDOut);
  }

  /**
   * @notice Processes USDC redemptions, this will redeem via USDC custodian if there is sufficient
   *         balance or utilize the USDC custodians redemption amount, and take excess from RFR yielding
   *         backing
   * @dev Requires frxUSD to be transferred to this contract
   * @param amount The amount of frxUSD to redeem for USDC
   * @return usdcOut The amount of USDC sent to the user via this call
   */
  function processRedemption(uint256 amount) external payable returns (uint256 usdcOut) {
    if (factory.isPaused()) revert Paused();

    if (_asset != address(0)) amount = _redeemAsset(_asset, amount);

    // Verify sufficient frxUSD balance
    if (frxUSD.balanceOf(address(this)) < amount) revert InsufficientBalance();

    // Read in external variables from fractory
    IRWAUSDCRedeemer rwaRedeemer = factory.rwaRedeemer();
    IFrxUSDCustodian usdcCustodian = factory.frxUSDCustodian();

    // Set the amount we plan on redeeming
    uint256 amountToRedeem = amount;

    // Read in the amount available to redeem
    (, , , uint256 maxRWARedeemable) = IFrxUSDCustodian(rwaRedeemer.frxUSDCustodian()).mdwrComboView();
    (, , , uint256 maxUsdcRedeemable) = usdcCustodian.mdwrComboView();

    // Check to see if the amount requested to be redeemed is able to be serviced
    if (amount > maxRWARedeemable + maxUsdcRedeemable) revert SizeTooLarge();

    // If there is sufficient funds in the USDC Custodian, redeem via that path
    // else redeem partially via the non yielding assets
    if (maxUsdcRedeemable >= amount) {
      frxUSD.approve(address(usdcCustodian), amount);
      usdcOut = usdcCustodian.redeem(amount, address(this), address(this));
      amount = 0;
    } else if (amount > maxUsdcRedeemable && maxUsdcRedeemable > 0) {
      amount -= maxUsdcRedeemable;
      frxUSD.approve(address(usdcCustodian), maxUsdcRedeemable);
      usdcOut = usdcCustodian.redeem(maxUsdcRedeemable, address(this), address(this));
    }

    // If there is excess frxUSD to be redeemed utilize yield bearing reserves
    if (amount > 0) {
      frxUSD.approve(address(rwaRedeemer), amount);
      usdcOut += rwaRedeemer.redeemRWA(amount);
    }

    // Handle USDC transfer based on destination chain
    if (targetEid == 30_101) {
      // Ethereum mainnet
      // Direct transfer if target is on the same chain (Ethereum)
      USDC.transfer(address(uint160(uint256(targetAddress))), usdcOut);
    } else if (targetEid == 30_380) {
      USDC.approve(STARGATE_USDCE_POOL, usdcOut);
      IStargatePoolUSDC.SendParam memory params = IStargatePoolUSDC.SendParam({
        dstEid: targetEid,
        to: targetAddress,
        amountLD: usdcOut,
        minAmountLD: usdcOut,
        extraOptions: hex"",
        composeMsg: hex"",
        oftCmd: hex""
      });
      IStargatePoolUSDC.MessagingFee memory fee = IStargatePoolUSDC.MessagingFee({
        nativeFee: msg.value,
        lzTokenFee: 0
      });
      IStargatePoolUSDC(STARGATE_USDCE_POOL).send{ value: msg.value }(params, fee, msg.sender);
    } else {
      // Cross chain transfer via CCTPV2
      address cctpTokenMessenger = factory.cctpTokenMessengerV2();
      uint32 cctpDestinationDomain = factory.eidToCCTPDomain(targetEid);
      if (cctpTokenMessenger == address(0) || cctpDestinationDomain == 0) {
        revert CCTPNotConfiguredForThisChain();
      }

      bytes32 recipient = targetAddress;
      // If the target is SOL set USDC ATA as recipient
      if (targetEid == 30168) recipient = targetUsdcAtaAddress;
      if (recipient == bytes32(0)) revert AtaAccountNotInitialized();

      USDC.approve(cctpTokenMessenger, usdcOut);
      ITokenMessenger(cctpTokenMessenger).depositForBurn(
        usdcOut,
        cctpDestinationDomain,
        recipient,
        address(USDC),
        bytes32(0),
        0,
        2000
      );
      _refundExcess();
    }

    emit ProcessedRedemption(targetEid, targetAddress, amountToRedeem, usdcOut);
  }

  /**
   * @notice Estimates the messaging fee for cross-chain transfer
   * @dev Uses the RemoteHop interface to get the fee estimate
   * @param amount The amount of USDC to be transferred
   * @return fee The estimated messaging fee for the transfer
   */
  function quote(uint256 amount) external view returns (IRemoteHop.MessagingFee memory fee) {
    (IFrxUSDCustodian frxUSDCustodian, IRemoteHop remoteHop) = factory.getCustodianAndHop();
    if (_asset == address(0)) {
      uint256 frxUSDAmount = frxUSDCustodian.previewDeposit(amount);
      fee.nativeFee = remoteHop.quote(oft, targetEid, targetAddress, frxUSDAmount, 0, hex"");
    } else {
      uint256 frxUSDAmount = frxUSDCustodian.previewDeposit(amount);
      fee.nativeFee = IRouter(router).quote(targetEid, address(uint160(uint(targetAddress))), frxUSDAmount);
    }
  }

  /**
   * @notice Admin function to recover any ERC20 tokens accidentally sent to this contract
   * @dev Can only be called by the factory (contract owner)
   * @param tokenAddress The address of the token to recover
   * @param tokenAmount  The amount of tokens to recover
   * @param recipient    The address to send the recovered tokens to
   */
  function recoverERC20(address tokenAddress, uint256 tokenAmount, address recipient) external {
    if (msg.sender != address(factory)) revert Forbidden();
    SafeERC20.safeTransfer(IERC20(tokenAddress), recipient, tokenAmount);
  }

  /**
   * @notice Function to retroactively set the branded router address on the deposit contract
   * @param _router The address of the branded router to set
   */
  function setBrandedRouter(address _router) external {
    if (msg.sender != factory.owner()) revert Forbidden();
    router = _router;
  }

  /**
   * @notice Function to retroactively set the branded custodian address on the deposit contract
   * @param _custodian The address of the branded custodian to set
   */
  function setBrandedCustodian(address _custodian) external {
    if (msg.sender != factory.owner()) revert Forbidden();
    custodian = _custodian;
  }

  /**
   * @notice Helper function to convert units in 1e6 to units in 1e18
   * @param amount1e6 The amount in 1e6 to scale up to 1e18
   */
  function scaleUpTo1e18(uint256 amount1e6) public pure returns (uint256) {
    return amount1e6 * 1e12;
  }

  /**
   * @notice Helper function to convert units in 1e18 to units in 1e6
   * @param amount1e18 The amount in 1e18 to scale down to 1e6
   */
  function scaleDownTo1e6(uint256 amount1e18) public pure returns (uint256) {
    return amount1e18 / 1e12;
  }

  /**
   * @notice View function to return the asset associated with this contract
   */
  function asset() external view returns (address) {
    if (_asset == address(0)) return address(frxUSD);
    else return _asset;
  }

  /**
   * @notice Internal helper function to refund the contract's entire ETH balance to the caller
   * @dev Intended to return any excess msg.value (e.g., gas payments) held by this contract
   */
  function _refundExcess() internal {
    uint256 balance = address(this).balance;
    if (balance > 0) {
      (bool success, ) = msg.sender.call{ value: balance }("");
      if (!success) revert RefundFailed();
    }
  }

  /**
   * @notice Helper function to allow for the minting of a Branded Asset
   * @param _brandedAsset The Branded Asset to mint
   * @param _amount       The amount of frxUSD to use to mint these branded assets
   */
  function _mintAsset(address _brandedAsset, uint256 _amount) internal returns (uint256 out) {
    frxUSD.approve(custodian, _amount);
    out = IBrandedCustodian(custodian).deposit(_amount, address(uint160(uint(targetAddress))));
  }

  /**
   * @notice Helper function to facilitate the minting and sending of a Branded Asset
   * @param _brandedAsset The Branded Asset to mint and send
   * @param _amount       The amount of frxUSD to use to mint the branded asset and send
   */
  function _mintAndSend(address _brandedAsset, uint256 _amount) internal returns (uint256 out) {
    frxUSD.approve(router, _amount);
    out = IRouter(router).mintAndSend{ value: msg.value }(targetEid, address(uint160(uint(targetAddress))), _amount);
  }

  /**
   * @notice Helper function to facilitate the redemption of a Branded token
   * @param _brandedAsset The asset to redeem
   * @param _amount       The amount of Branded Asset to redeem
   */
  function _redeemAsset(address _brandedAsset, uint256 _amount) internal returns (uint256 out) {
    IERC20(_brandedAsset).approve(custodian, _amount);
    out = IBrandedCustodian(custodian).redeem(_amount, address(this), address(this));
  }

  /**
   * @notice Helper function to determine the version of the implementation contract
   * @return major The major version of the contract
   * @return minor The minor version of the contract
   * @return patch The patch number of the contract
   */
  function version() public pure returns (uint256 major, uint256 minor, uint256 patch) {
    major = 4;
    minor = 0;
    patch = 0;
  }
}
