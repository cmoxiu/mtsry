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
// ====================== FraxNetDepositFactory =======================
// ====================================================================
// Frax Finance: https://github.com/FraxFinance

import { Ownable2Step, Ownable } from "@openzeppelin/contracts/access/Ownable2Step.sol";
import { IFrxUSDCustodian } from "src/interfaces/IFrxUSDCustodian.sol";
import { IBrandedFactory } from "src/BrandedStablecoin/interfaces/IBrandedFactory.sol";
import { IRWAUSDCRedeemer } from "src/interfaces/IRWAUSDCRedeemer.sol";
import { IRemoteHop } from "src/interfaces/IRemoteHop.sol";
import { IFraxNetDeposit } from "src/interfaces/IFraxNetDeposit.sol";
import { BeaconProxy } from "@openzeppelin/contracts/proxy/beacon/BeaconProxy.sol";
import { FraxBeacon } from "src/FraxBeacon.sol";
import { FraxNetDeposit } from "src/FraxNetDeposit.sol";

/**
 * @title FraxNetDepositFactory
 * @notice Factory contract to create FraxNetDeposit contracts using the minimal proxy pattern
 * @dev Uses EIP-1167 clones for gas-efficient deployment of multiple FraxNetDeposit instances
 */
contract FraxNetDepositFactory is Ownable2Step {
  /// @notice Whether the factory was initialized
  bool public wasInitialized;

  /// @notice Reference to the FrxUSDCustodian contract that mints frxUSD
  IFrxUSDCustodian public frxUSDCustodian;

  /// @notice Interface for cross-chain communication
  IRemoteHop public remoteHop;

  /// @notice Array of all FraxNetDeposit contracts created by this factory
  /// @dev Used for tracking and enumeration of deployed instances
  IFraxNetDeposit[] public fraxNetDepositContracts;

  /// @notice Mapping to check if a given address is a FraxNetDeposit contract
  /// @dev Used for quick lookups to verify contract type
  mapping(address => bool) public isFraxNetDeposit;

  /// @notice Mapping to check if a given address is an operator
  /// @dev Operators are allowed to call the process function in FraxNetDeposit
  mapping(address => bool) public operators;

  /// @notice RWARedeemer contract to redeem larger frxUSD redemptions for USDC via RWAs
  /// @dev If set to `address(0)` all redemptions will go through USDC custodian
  IRWAUSDCRedeemer public rwaRedeemer;

  /// @notice Circle's CCTP Token Messenger Contract, used to transfer USDC to dst chain
  /// @dev Docs here: https://developers.circle.com/stablecoins/cctp-getting-started
  address public cctpTokenMessenger;

  /// @notice Mapping from L0 Eid's to CCTP Domains
  /// @dev Will return `0` if CCTP domain does not exist, with exception of EID `30101`
  ///      EID `30101` maps to ethereum on L0 which has a CCTP domain of `0`
  mapping(uint32 => uint32) public eidToCCTPDomain;

  /// @notice Threshold to redeem via USDC custodian or RWA Redeemer
  /// @dev redemptions lte to this threshold will go via USDC custodian
  ///      redemptions gt this threshold will go via RWA Redeemer
  uint256 public rwaRedemptionThreshold = type(uint256).max;

  /// @notice Beacon contract which controls the implementation to which the child proxy
  ///         contracts delegate to
  FraxBeacon public beaconContract;

  /// @notice Circle's CCTP Token Messenger Contract, used to transfer USDC to dst chain
  /// @dev Docs here: https://developers.circle.com/stablecoins/cctp-getting-started
  address public cctpTokenMessengerV2;

  /// @notice Pause functionality for contract deployed via the factory;
  bool public isPaused;

  /// @notice BrandedFactory interface to validate branded stablecoins
  /// @dev Used to ensure only branded stablecoins are used in branded FraxNetDeposit
  IBrandedFactory public brandFactory;

  /**
   * @notice Event emitted when a new FraxNetDeposit contract is created
   * @param newContract   The address of the newly created FraxNetDeposit contract
   * @param targetEid     The LayerZero endpoint ID of the destination chain
   * @param targetAddress The recipient address on the target chain (in bytes32 format)
   */
  event FraxNetDepositCreated(
    IFraxNetDeposit indexed newContract,
    uint32 indexed targetEid,
    bytes32 indexed targetAddress
  );

  /**
   * @notice Event emitted when the FrxUSDCustodian contract is updated
   * @param frxUSDCustodian The new FrxUSDCustodian contract address
   */
  event FrxUSDCustodianSet(IFrxUSDCustodian indexed frxUSDCustodian);

  /**
   * @notice Event emitted when the BrandedFactory contract is updated
   * @param brandFactory The new BrandedFactory contract address
   */
  event BrandedFactorySet(IBrandedFactory indexed brandFactory);

  /**
   * @notice Event emitted when the RemoteHop contract is updated
   * @param remoteHop The new RemoteHop contract address
   */
  event RemoteHopSet(IRemoteHop indexed remoteHop);

  /**
   * @notice Event emitted when an operator is set or unset
   * @param operator The address of the operator
   * @param isOp     True if the address is an operator, false otherwise
   */
  event OperatorSet(address indexed operator, bool isOp);

  /**
   * @notice Event emitted when the `rwaRedemptionThreshold` is called
   * @param oldThreshold The previous redemption threshold to use RWA Redeemer
   * @param newThreshold The new redemption threshold to use RWA Redeemer
   */
  event RwaRedemptionThresholdSet(uint256 oldThreshold, uint256 newThreshold);

  /**
   * @notice Event emitted when `setCCTPTokenMessenger` is called
   * @param oldTokenMessenger The previously set CCTP Token Messenger address
   * @param newTokenMessenger The updated CCTP Token Messenger address
   */
  event CCTPTokenMessengerSet(address oldTokenMessenger, address newTokenMessenger);

  /**
   * @notice Event emitted when `setRwaRedeemer` is called
   * @param oldRwaRedeemer The previously set RWARedeemer contract
   * @param newRwaRedeemer The updated RWARedeemer contract
   */
  event RwaRedeemerSet(IRWAUSDCRedeemer oldRwaRedeemer, IRWAUSDCRedeemer newRwaRedeemer);

  /**
   * @notice Event emitted when `setEidToCCTPDomain` is called
   * @param l0Eid                    The L0 EID to map to a CCTP Domain
   * @param correspondingCctpDomain  The corresponding CCTP Domain, for the given L0 EID
   */
  event LayerZeroEidToCCTPDomainSet(uint32 l0Eid, uint32 correspondingCctpDomain);

  /**
   * @notice Event emitted when `CCTPTokenMessengerV2Set` is called
   * @param oldTokenMessenger The previously set CCTP Token Messenger address
   * @param newTokenMessenger The updated CCTP Token Messenger address
   */
  event CCTPTokenMessengerV2Set(address oldTokenMessenger, address newTokenMessenger);

  /**
   * @notice Event emitted when `setPaused` is called
   * @param state The state change: true -> Paused | false -> unpaused
   */
  event IsPaused(bool state);

  /// @notice Constructor for implementation
  constructor() Ownable(msg.sender) {
    wasInitialized = true;
  }

  /**
   * @notice Initializes the factory with required dependencies
   * @param _frxUSDCustodian      The FrxUSDCustodian contract that handles frxUSD minting
   * @param _brandFactory         The BrandedFactory contract to validate branded stablecoins
   * @param _remoteHop            The RemoteHop interface for cross-chain communication
   * @param _cctpTokenMessenger   The CCTP interface for cross-chain communication
   * @param _rwaUsdcRedeemer      The Peripheral Custodian contract that facilitates redeeming
   *                              frxUSD to RWAs to USDC
   */
  function initialize(
    IFrxUSDCustodian _frxUSDCustodian,
    IBrandedFactory _brandFactory,
    IRemoteHop _remoteHop,
    address _cctpTokenMessenger,
    IRWAUSDCRedeemer _rwaUsdcRedeemer
  ) external {
    if (wasInitialized) revert AlreadyInitialized();
    wasInitialized = true;

    IFraxNetDeposit fraxNetDeposit = IFraxNetDeposit(payable(address(new FraxNetDeposit(address(this)))));
    beaconContract = new FraxBeacon(msg.sender, address(fraxNetDeposit));

    _transferOwnership(msg.sender);
    frxUSDCustodian = _frxUSDCustodian;
    brandFactory = _brandFactory;
    remoteHop = _remoteHop;
    cctpTokenMessenger = _cctpTokenMessenger;
    rwaRedeemer = _rwaUsdcRedeemer;

    eidToCCTPDomain[30_101] = 0;
    eidToCCTPDomain[30_106] = 1;
    eidToCCTPDomain[30_111] = 2;
    eidToCCTPDomain[30_110] = 3;
    eidToCCTPDomain[30_168] = 5;
    eidToCCTPDomain[30_184] = 6;
    eidToCCTPDomain[30_109] = 7;
  }

  /**
   * @notice Creates a new FraxNetDeposit contract for a specific target chain and address
   * @dev Uses deterministic deployment to ensure consistency and predictability
   * @param _targetEid     The LayerZero endpoint ID of the destination chain
   * @param _targetAddress The recipient address on the target chain (in bytes32 format)
   * @param _targetUsdcAtaAddress The usdc ATA of the target address, needed when sending to SOL
   * @return newContract   The newly created FraxNetDeposit contract
   */
  function createFraxNetDeposit(
    uint32 _targetEid,
    bytes32 _targetAddress,
    bytes32 _targetUsdcAtaAddress
  ) external returns (IFraxNetDeposit newContract) {
    // Clone the implementation contract using deterministic deployment
    // The salt is a hash of the target chain ID and address to ensure uniqueness
    newContract = deployFraxNetDepositDeterministic(address(0), _targetEid, _targetAddress, _targetUsdcAtaAddress);

    // Add the new contract to the list of FraxNetDeposit contracts
    fraxNetDepositContracts.push(newContract);
    isFraxNetDeposit[address(newContract)] = true;
    emit FraxNetDepositCreated(newContract, _targetEid, _targetAddress);
  }

  function createBrandedFraxNetDeposit(
    address _asset,
    uint32 _targetEid,
    bytes32 _targetAddress,
    bytes32 _targetUsdcAtaAddress
  ) external returns (IFraxNetDeposit newContract) {
    // validate that the asset is a branded stablecoin
    (, address router, ) = brandFactory.brandedTokenToUtils(_asset);
    if (router == address(0)) revert AssetNotRecognized(_asset);

    // Clone the implementation contract using deterministic deployment
    // The salt is a hash of the target chain ID and address to ensure uniqueness
    newContract = deployFraxNetDepositDeterministic(_asset, _targetEid, _targetAddress, _targetUsdcAtaAddress);

    // Add the new contract to the list of FraxNetDeposit contracts
    fraxNetDepositContracts.push(newContract);
    isFraxNetDeposit[address(newContract)] = true;
    emit FraxNetDepositCreated(newContract, _targetEid, _targetAddress);
  }

  /**
   * @notice Internal function for creating a new beacon proxy, w/ this factory as
   *         the beacon
   * @param _targetEid            The LayerZero endpoint ID of the destination chain
   * @param _targetAddress        The recipient address on the target chain (in bytes32 format)
   * @param _targetUsdcAtaAddress The usdc ATA of the target address, needed when sending to SOL
   * @return newContract   The newly created FraxNetDeposit contract
   */
  function deployFraxNetDepositDeterministic(
    address _asset,
    uint32 _targetEid,
    bytes32 _targetAddress,
    bytes32 _targetUsdcAtaAddress
  ) internal returns (IFraxNetDeposit newContract) {
    bytes memory creationCode = abi.encodePacked(
      type(BeaconProxy).creationCode,
      abi.encode(address(beaconContract), hex"")
    );
    if (_asset == address(0)) {
      bytes memory saltPreImage = abi.encode(_targetEid, _targetAddress);
      if (_targetEid == 30168) {
        if (_targetUsdcAtaAddress == bytes32(0)) revert AtaAccountNotInitialized();
        saltPreImage = abi.encode(saltPreImage, _targetUsdcAtaAddress);
      } else {
        if (_targetUsdcAtaAddress != bytes32(0)) revert AtaAccountShouldBeNull();
      }
      bytes32 salt = keccak256(saltPreImage);
      address _newContract;
      assembly {
        _newContract := create2(0, add(creationCode, 0x20), mload(creationCode), salt)
      }
      if (_newContract == address(0)) revert Create2Failed();
      newContract = IFraxNetDeposit(payable(_newContract));
      newContract.initialize(_targetEid, _targetAddress, _targetUsdcAtaAddress);
    } else {
      bytes memory saltPreImage = abi.encode(_asset, _targetEid, _targetAddress);
      if (_targetEid == 30168) revert NotSupported();
      if (_targetUsdcAtaAddress != bytes32(0)) revert AtaAccountShouldBeNull();
      bytes32 salt = keccak256(saltPreImage);
      address _newContract;
      assembly {
        _newContract := create2(0, add(creationCode, 0x20), mload(creationCode), salt)
      }
      newContract = IFraxNetDeposit(payable(_newContract));
      newContract.initialize(_asset, _targetEid, _targetAddress, _targetUsdcAtaAddress);
    }
  }

  /**
   * @notice Predicts the address where a FraxNetAccount contract would be deployed
   * @dev Useful for integration testing and verification before actual deployment
   * @param _targetEid     The LayerZero endpoint ID of the destination chain
   * @param _targetAddress The recipient address on the target chain (in bytes32 format)
   * @return The address where the FraxNetAccount contract would be deployed
   */
  function getDeploymentAddress(
    uint32 _targetEid,
    bytes32 _targetAddress,
    bytes32 _targetUsdcAtaAddress
  ) external view returns (address) {
    bytes memory saltPreImage = abi.encode(_targetEid, _targetAddress);
    if (_targetEid == 30168) {
      if (_targetUsdcAtaAddress == bytes32(0)) revert AtaAccountNotInitialized();
      saltPreImage = abi.encode(saltPreImage, _targetUsdcAtaAddress);
    } else {
      if (_targetUsdcAtaAddress != bytes32(0)) revert AtaAccountShouldBeNull();
    }
    bytes32 salt = keccak256(saltPreImage);
    bytes memory creationCode = abi.encodePacked(
      type(BeaconProxy).creationCode,
      abi.encode(address(beaconContract), hex"")
    );
    bytes32 _hash = keccak256(abi.encodePacked(bytes1(0xff), address(this), salt, keccak256(creationCode)));
    return address(uint160(uint256(_hash)));
  }

  /**
   * @notice Predicts the address where a branded FraxNetDeposit contract would be deployed
   * @dev Useful for integration testing and verification before actual deployment
   * @param _asset         The asset address for the branded stablecoin
   * @param _targetEid     The LayerZero endpoint ID of the destination chain
   * @param _targetAddress The recipient address on the target chain (in bytes32 format)
   * @return The address where the branded FraxNetDeposit contract would be deployed
   */
  function getBrandedDeploymentAddress(
    address _asset,
    uint32 _targetEid,
    bytes32 _targetAddress
  ) external view returns (address) {
    bytes memory saltPreImage = abi.encode(_asset, _targetEid, _targetAddress);
    if (_targetEid == 30168) revert NotSupported();
    bytes32 salt = keccak256(saltPreImage);
    bytes memory creationCode = abi.encodePacked(
      type(BeaconProxy).creationCode,
      abi.encode(address(beaconContract), hex"")
    );
    bytes32 _hash = keccak256(abi.encodePacked(bytes1(0xff), address(this), salt, keccak256(creationCode)));
    return address(uint160(uint256(_hash)));
  }

  /**
   * @notice Returns the number of FraxNetDeposit contracts created by this factory
   * @return The length of the FraxNetDeposit array
   */
  function fraxNetDepositContractsLength() external view returns (uint256) {
    return fraxNetDepositContracts.length;
  }

  /**
   * @notice Admin function to recover ERC20 tokens stuck in any FraxNetDeposit contract
   * @dev Can only be called by the owner of the factory
   * @param tokenAddress           The address of the token to recover
   * @param tokenAmount            The amount of tokens to recover
   * @param fraxNetDepositContract The specific FraxNetDeposit contract to recover tokens from
   */
  function recoverERC20(
    address tokenAddress,
    uint256 tokenAmount,
    IFraxNetDeposit fraxNetDepositContract,
    address recipient
  ) external onlyOwner {
    fraxNetDepositContract.recoverERC20(tokenAddress, tokenAmount, recipient);
  }

  /**
   * @notice Admin function to set a new FrxUSDCustodian contract
   * @dev Can only be called by the owner of the factory
   * @param _frxUSDCustodian The new FrxUSDCustodian contract address
   */
  function setFrxUSDCustodian(IFrxUSDCustodian _frxUSDCustodian) external onlyOwner {
    frxUSDCustodian = _frxUSDCustodian;
    emit FrxUSDCustodianSet(_frxUSDCustodian);
  }

  /**
   * @notice Admin function to set a new BrandedFactory contract
   * @dev Can only be called by the owner of the factory
   * @param _brandFactory The new BrandedFactory contract address
   */
  function setBrandedFactory(IBrandedFactory _brandFactory) external onlyOwner {
    brandFactory = _brandFactory;
    emit BrandedFactorySet(_brandFactory);
  }

  /**
   * @notice Admin function to set a new RemoteHop contract
   * @dev Can only be called by the owner of the factory
   * @param _remoteHop The new RemoteHop contract address
   */
  function setRemoteHop(IRemoteHop _remoteHop) external onlyOwner {
    remoteHop = _remoteHop;
    emit RemoteHopSet(_remoteHop);
  }

  function setOperator(address operator, bool isOp) external onlyOwner {
    operators[operator] = isOp;
    emit OperatorSet(operator, isOp);
  }

  /**
   * @notice Returns the addresses of the FrxUSDCustodian and RemoteHop contracts
   * @return frxUSDCustodian_ The address of the FrxUSDCustodian contract
   * @return remoteHop_       The address of the RemoteHop contract
   */
  function getCustodianAndHop() external view returns (IFrxUSDCustodian frxUSDCustodian_, IRemoteHop remoteHop_) {
    frxUSDCustodian_ = frxUSDCustodian;
    remoteHop_ = remoteHop;
  }

  /**
   * @notice Verifies if the given address is an operator
   * @dev Operators are allowed to call the process function in FraxNetDeposit
   * @param operator The address to check
   * @return True if the address is an operator, false otherwise
   */
  function isOperator(address operator) external view returns (bool) {
    return owner() == operator || operators[operator];
  }

  /**
   * @notice Sets the redemption threshold to redeem via RWA Redeemer
   * @dev If the amount to redeem is gt this threshold -> RWA Redeemer | lte -> USDC custodian
   * @param newThreshold The updated threshold
   */
  function setRwaRedemptionThreshold(uint256 newThreshold) external onlyOwner {
    emit RwaRedemptionThresholdSet(rwaRedemptionThreshold, newThreshold);
    rwaRedemptionThreshold = newThreshold;
  }

  /**
   * @notice Sets the RwaUSDCRedeemer contract address
   * @dev If set to `address(0)` all redemption will go through IFrxUSDCustodian
   * @param newRwaRedeemer The address of the new RWAUSDCRedeemer contract
   */
  function setRwaRedeemer(IRWAUSDCRedeemer newRwaRedeemer) external onlyOwner {
    emit RwaRedeemerSet(rwaRedeemer, newRwaRedeemer);
    rwaRedeemer = newRwaRedeemer;
  }

  /**
   * @notice Sets the `cctpTokenMessenger` contract address
   * @dev If set to `address(0)` all redemptions using CCTP will revert
   * @param newTokenMessenger The new CCTP Token Messenger contract to use
   */
  function setCCTPTokenMessenger(address newTokenMessenger) external onlyOwner {
    emit CCTPTokenMessengerSet(cctpTokenMessenger, newTokenMessenger);
    cctpTokenMessenger = newTokenMessenger;
  }

  /**
   * @notice Sets the CCTP Domain for a given L0 EID
   * @dev L0 EID and CCTP Domain SHOULD CORRESPOND TO THE SAME CHAIN!
   * @dev Setting `_cctpDomain`to 0 will result in CCTP redemptions being disabled
   * @param _eid          The L0 EID corresponding to the CCTP domain
   * @param _cctpDomain   The CCTP Domain for the same chain represented by `_
   */
  function setEidToCCTPDomain(uint32 _eid, uint32 _cctpDomain) external onlyOwner {
    eidToCCTPDomain[_eid] = _cctpDomain;
    emit LayerZeroEidToCCTPDomainSet(_eid, _cctpDomain);
  }

  /**
   * @notice Sets the `cctpTokenMessengerV2` contract address
   * @dev If set to `address(0)` all redemptions using CCTP will revert
   * @param newTokenMessenger The new CCTP Token Messenger contract to use
   */
  function setCCTPTokenMessengerV2(address newTokenMessenger) external onlyOwner {
    emit CCTPTokenMessengerV2Set(cctpTokenMessengerV2, newTokenMessenger);
    cctpTokenMessengerV2 = newTokenMessenger;
  }

  /**
   * @notice Setter for `isPaused` variable, this will pause all process actions on child contracts
   * @param state the value for `isPaused` variable: true -> Paused | false -> unpaused
   */
  function setPaused(bool state) external {
    if (!operators[msg.sender]) revert NotOperator();
    isPaused = state;
    emit IsPaused(state);
  }

  /**
   * @notice Helper function to determine the version of the implementation contract
   * @return major The major version of the contract
   * @return minor The minor version of the contract
   * @return patch The patch number of the contract
   */
  function version() public pure returns (uint256 major, uint256 minor, uint256 patch) {
    major = 1;
    minor = 0;
    patch = 0;
  }

  error Create2Failed();
  error AlreadyInitialized();
  error AtaAccountNotInitialized();
  error AtaAccountShouldBeNull();
  error NotOperator();
  error NotSupported();
  error AssetNotRecognized(address asset);
}
