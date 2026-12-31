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
// =================== RWARedemptionCoordinator =======================
// ====================================================================
// Frax Finance: https://github.com/FraxFinance

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import { FrxUSDCustodian } from "../FrxUSDCustodian.sol";
import { IRWAUSDCRedeemer } from "../interfaces/IRWAUSDCRedeemer.sol";
import { Ownable2Step, Ownable } from "@openzeppelin/contracts/access/Ownable2Step.sol";

/**
 * @title RWARedemptionCoordinator Implementation Contract
 * @author Frax Finance
 * @notice Implementation Contract used to redeem RWA's for USDC
 */
contract RWARedemptionCoordinator is Ownable2Step {
    /// @notice Storage Slot 2 - The maximum slippage % base 1e5
    uint256 public maxSlippage;
    /// @notice Storage Slot 3 - Whether contract was init'd
    bool public wasInitialized;

    /// @notice Remainder of Variables are embedded in impl bytecode
    IERC20 public constant frxUSD = IERC20(0xCAcd6fd266aF91b8AeD52aCCc382b4e165586E29);
    IERC20 public constant USDC = IERC20(0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48);
    IERC20 public immutable RWA;
    FrxUSDCustodian public immutable frxUSDCustodian;
    IRWAUSDCRedeemer public immutable rwaUSDCRedeemer;
    uint256 public constant PERCENT_SCALE = 1e5;

    constructor(address _RWA, address _frxUSDCustodian, address _rwaUSDCRedeemer) Ownable(msg.sender) {
        RWA = IERC20(_RWA);
        frxUSDCustodian = FrxUSDCustodian(_frxUSDCustodian);
        rwaUSDCRedeemer = IRWAUSDCRedeemer(_rwaUSDCRedeemer);
        wasInitialized = true;
    }
    /**
     * @notice Initialization function to be called during `upgradeToAndCall`
     * @param _maxSlippage The maximum slippage for `redeemRWA`, settable post deployment
     */

    function initialize(uint256 _maxSlippage) external {
        _transferOwnership(msg.sender);
        if (wasInitialized) revert AlreadyInitialized();
        wasInitialized = true;
        maxSlippage = _maxSlippage;
    }

    /**
     * @notice Function called by `FraxNetDeposit` contract to enable swapping of RWA's to USDC
     * @param amount The amount of frxUSD to redeem
     * @return amountUSDCOut The amount of USDC out
     */
    function redeemRWA(uint256 amount) external returns (uint256 amountUSDCOut) {
        uint256 minAmountOut = (scaleDownTo1e6(amount) * maxSlippage) / PERCENT_SCALE;
        frxUSD.transferFrom(msg.sender, address(this), amount);
        frxUSD.approve(address(frxUSDCustodian), amount);
        uint256 amountRWAOut = frxUSDCustodian.redeem(amount, address(this), address(this));
        RWA.approve(address(rwaUSDCRedeemer), amountRWAOut);
        rwaUSDCRedeemer.redeem(amountRWAOut);
        amountUSDCOut = USDC.balanceOf(address(this));
        require(amountUSDCOut >= minAmountOut, "RWARedeemer: INSUFFICIENT_OUTPUT_AMOUNT");
        USDC.transfer(msg.sender, amountUSDCOut);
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
     * @notice Admin gated function to set the max slippage for RWA Redeemptions
     * @param newSlippage The new `maxSlippage` in 1e5
     */
    function setMaxSlippage(uint256 newSlippage) external onlyOwner {
        if (newSlippage > PERCENT_SCALE) revert MaxSlippageTooHigh();
        emit MaxSlippageSet(maxSlippage, newSlippage);
        maxSlippage = newSlippage;
    }

    /**
     * @notice Event emitted when `setMaxSlippage` is called
     * @param oldSlippage The previously set maximum slippage, denominated in 1e5
     * @param newSlippage The new maximum slippage, denominated in 1e5
     */
    event MaxSlippageSet(uint256 oldSlippage, uint256 newSlippage);

    /// @notice Error Emitted when max slippage set gt 100%
    error MaxSlippageTooHigh();
    /// @notice Error Emitted when attempting to re init
    error AlreadyInitialized();
}
