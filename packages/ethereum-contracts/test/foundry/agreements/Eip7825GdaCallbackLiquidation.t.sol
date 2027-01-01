// SPDX-License-Identifier: AGPLv3
pragma solidity ^0.8.23;

import { console } from "forge-std/console.sol";
import { FoundrySuperfluidTester, SuperTokenV1Library } from "../FoundrySuperfluidTester.t.sol";
import { Superfluid } from "../../../contracts/superfluid/Superfluid.sol";
import { CallbackUtils } from "../../../contracts/libs/CallbackUtils.sol";
import {
    ISuperfluid,
    ISuperApp,
    ISuperToken,
    SuperAppDefinitions
} from "../../../contracts/interfaces/superfluid/ISuperfluid.sol";
import { ISuperfluidPool } from "../../../contracts/interfaces/agreements/gdav1/ISuperfluidPool.sol";

/// @dev Minimal SuperApp whose termination callback exhausts all forwarded gas.
contract GasExhaustingTerminateApp is ISuperApp {
    constructor(ISuperfluid host) {
        host.registerApp(
            SuperAppDefinitions.APP_LEVEL_FINAL
                | SuperAppDefinitions.BEFORE_AGREEMENT_CREATED_NOOP
                | SuperAppDefinitions.AFTER_AGREEMENT_CREATED_NOOP
                | SuperAppDefinitions.BEFORE_AGREEMENT_UPDATED_NOOP
                | SuperAppDefinitions.AFTER_AGREEMENT_UPDATED_NOOP
                | SuperAppDefinitions.BEFORE_AGREEMENT_TERMINATED_NOOP
        );
    }

    function beforeAgreementCreated(ISuperToken, address, bytes32, bytes calldata, bytes calldata)
        external
        pure
        returns (bytes memory)
    {
        return "";
    }

    function afterAgreementCreated(ISuperToken, address, bytes32, bytes calldata, bytes calldata, bytes calldata ctx)
        external
        pure
        returns (bytes memory)
    {
        return ctx;
    }

    function beforeAgreementUpdated(ISuperToken, address, bytes32, bytes calldata, bytes calldata)
        external
        pure
        returns (bytes memory)
    {
        return "";
    }

    function afterAgreementUpdated(ISuperToken, address, bytes32, bytes calldata, bytes calldata, bytes calldata ctx)
        external
        pure
        returns (bytes memory)
    {
        return ctx;
    }

    function beforeAgreementTerminated(ISuperToken, address, bytes32, bytes calldata, bytes calldata)
        external
        pure
        returns (bytes memory)
    {
        return "";
    }

    function afterAgreementTerminated(ISuperToken, address, bytes32, bytes calldata, bytes calldata, bytes calldata)
        external
        pure
        returns (bytes memory)
    {
        CallbackUtils.consumeAllGas();
        return "";
    }
}

/// @notice Red/green regression test for EIP-7825 (16,777,216 tx gas cap) with a sender connected
///         to 256 cold GDA pools streaming to a gas-exhausting SuperApp:
///         - At 12M CALLBACK_GAS_LIMIT: liquidation reverts with HOST_NEED_MORE_GAS() (unliquidatable).
///         - At 5M CALLBACK_GAS_LIMIT: liquidation succeeds, jails the SuperApp, and closes the flow.
contract Eip7825GdaCallbackLiquidationTest is FoundrySuperfluidTester {
    using SuperTokenV1Library for ISuperToken;

    uint256 internal constant EIP7825_TX_GAS_CAP = 16_777_216;
    uint32 internal constant MAX_GDA_SLOTS = 256;
    int96 internal constant GDA_FLOW_RATE = 1e6;
    int96 internal constant CFA_FLOW_RATE = 1e12;

    ISuperfluidPool[] internal pools;
    GasExhaustingTerminateApp internal app;

    constructor() FoundrySuperfluidTester(3) { }

    function setUp() public override {
        // Coverage builds disable optimization and add instrumentation, distorting exact gas-cap assertions.
        vm.skip(vm.envOr("IS_COVERAGE_TEST", false));
        super.setUp();

        // Connect alice (the stream sender) to all 256 GDA pool slots.
        pools = new ISuperfluidPool[](MAX_GDA_SLOTS);
        for (uint256 i = 0; i < MAX_GDA_SLOTS; ++i) {
            pools[i] = superToken.createPool(bob, poolConfig);
        }

        vm.startPrank(bob);
        for (uint256 i = 0; i < MAX_GDA_SLOTS; ++i) {
            pools[i].updateMemberUnits(alice, 1);
            superToken.distributeFlow(bob, pools[i], GDA_FLOW_RATE);
        }
        vm.stopPrank();

        vm.startPrank(alice);
        for (uint256 i = 0; i < MAX_GDA_SLOTS; ++i) {
            superToken.connectPool(pools[i]);
        }
        vm.stopPrank();

        // Open a CFA flow from alice to the SuperApp and make alice critical.
        app = new GasExhaustingTerminateApp(sf.host);
        vm.startPrank(alice);
        superToken.createFlow(address(app), CFA_FLOW_RATE);
        superToken.transfer(bob, superToken.balanceOf(alice));
        vm.stopPrank();
        vm.warp(block.timestamp + 1);
        assertTrue(superToken.isAccountCriticalNow(alice), "setup: alice must be critical");
    }

    function test_12mCallbackGasLimit_revertsNeedMoreGasUnderEip7825() public {
        _setHostCallbackGasLimit(12_000_000);
        _coolTargets();

        (bool ok, bytes memory ret, uint256 gasUsed) = _liquidateUnderCap();
        console.log("12M CALLBACK_GAS_LIMIT liquidation gasUsed:", gasUsed);

        assertFalse(ok, "12M callback budget + 256 cold GDA pools cannot fit EIP-7825");
        assertEq(bytes4(ret), ISuperfluid.HOST_NEED_MORE_GAS.selector, "expected HOST_NEED_MORE_GAS");
        assertFalse(sf.host.isAppJailed(ISuperApp(address(app))), "app stays unjailed on HOST_NEED_MORE_GAS");
        assertEq(superToken.getFlowRate(alice, address(app)), CFA_FLOW_RATE, "stream remains unliquidatable");
    }

    function test_5mCallbackGasLimit_jailsAndClosesUnderEip7825() public {
        _setHostCallbackGasLimit(5_000_000);
        _coolTargets();

        (bool ok, bytes memory ret, uint256 gasUsed) = _liquidateUnderCap();
        console.log("5M CALLBACK_GAS_LIMIT liquidation gasUsed:", gasUsed);

        assertTrue(ok, string(abi.encodePacked("5M liquidation failed: ", ret)));
        assertLt(gasUsed + 50_000, EIP7825_TX_GAS_CAP, "must leave room for tx intrinsic gas under EIP-7825");
        assertTrue(sf.host.isAppJailed(ISuperApp(address(app))), "gas-exhausting app must be jailed");
        assertEq(superToken.getFlowRate(alice, address(app)), 0, "stream must close");
    }

    function _setHostCallbackGasLimit(uint64 callbackGasLimit) internal {
        // FoundrySuperfluidTester deploys Host non-upgradeable (no UUPS proxy), so etch new Host
        // runtime bytecode with the desired CALLBACK_GAS_LIMIT immutable while preserving storage.
        Superfluid newHostLogic = new Superfluid(
            sf.host.NON_UPGRADABLE_DEPLOYMENT(),
            sf.host.APP_WHITE_LISTING_ENABLED(),
            callbackGasLimit,
            address(sf.host.SIMPLE_FORWARDER()),
            sf.host.getERC2771Forwarder(),
            address(sf.host.getSimpleACL())
        );
        vm.etch(address(sf.host), address(newHostLogic).code);
        assertEq(sf.host.CALLBACK_GAS_LIMIT(), callbackGasLimit, "CALLBACK_GAS_LIMIT not updated");
    }

    function _coolTargets() internal {
        vm.cool(address(superToken));
        vm.cool(address(sf.host));
        vm.cool(address(sf.cfa));
        vm.cool(address(sf.ida));
        vm.cool(address(sf.gda));
        vm.cool(address(sf.governance));
        vm.cool(address(app));
        uint256 nPools = pools.length;
        for (uint256 i = 0; i < nPools; ++i) {
            vm.cool(address(pools[i]));
        }
    }

    function _liquidateUnderCap() internal returns (bool ok, bytes memory ret, uint256 gasUsed) {
        bytes memory callData = abi.encodeCall(
            sf.host.callAgreement,
            (
                sf.cfa,
                abi.encodeCall(sf.cfa.deleteFlow, (superToken, alice, address(app), "")),
                ""
            )
        );
        vm.prank(carol);
        uint256 gasBefore = gasleft();
        (ok, ret) = address(sf.host).call{ gas: EIP7825_TX_GAS_CAP }(callData);
        gasUsed = gasBefore - gasleft();
    }
}
