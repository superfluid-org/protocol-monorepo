// SPDX-License-Identifier: AGPLv3
pragma solidity ^0.8.23;

import { FoundrySuperfluidTester } from "../FoundrySuperfluidTester.t.sol";
import {
    ISuperfluid,
    ISuperToken,
    ISuperApp,
    SuperAppDefinitions
} from "../../../contracts/interfaces/superfluid/ISuperfluid.sol";
import { IConstantFlowAgreementV1 } from "../../../contracts/interfaces/agreements/IConstantFlowAgreementV1.sol";
import { CFASuperAppBase } from "../../../contracts/apps/CFASuperAppBase.sol";
import { SuperAppBase } from "../../../contracts/apps/SuperAppBase.sol";
import { SuperTokenV1Library } from "../../../contracts/apps/SuperTokenV1Library.sol";

/// @dev Minimal form of the subscription app's treasury stream created on termination.
contract UnfundedTerminationSuperApp is CFASuperAppBase {
    using SuperTokenV1Library for ISuperToken;

    address private immutable _receiver;

    constructor(ISuperfluid host, address receiver) CFASuperAppBase(host) {
        _receiver = receiver;
        selfRegister(false, false, true);
    }

    function onInFlowDeleted(ISuperToken token, address, int96, uint256, bytes calldata ctx)
        internal
        override
        returns (bytes memory)
    {
        return token.createFlowWithCtx(_receiver, 1e18, ctx);
    }

    function onOutFlowDeleted(ISuperToken token, address, int96, uint256, bytes calldata ctx)
        internal
        override
        returns (bytes memory)
    {
        return token.createFlowWithCtx(_receiver, 1e18, ctx);
    }
}

/// @dev Attempts to open an unfunded third-party flow via ACL inside a credit-bearing create callback.
contract UnfundedOperatorCreateSuperApp is CFASuperAppBase {
    using SuperTokenV1Library for ISuperToken;

    address private immutable _flowSender;
    address private immutable _receiver;

    constructor(ISuperfluid host, address flowSender, address receiver) CFASuperAppBase(host) {
        _flowSender = flowSender;
        _receiver = receiver;
        selfRegister(true, false, false);
    }

    function onFlowCreated(ISuperToken token, address, int96, bytes calldata ctx)
        internal
        override
        returns (bytes memory)
    {
        return token.createFlowFromWithCtx(_flowSender, _receiver, 1e18, ctx);
    }
}

/// @dev Attempts to open an unfunded CFA flow from an IDA callback (where appCreditGranted == 0).
contract UnfundedIDACallbackSuperApp is SuperAppBase {
    using SuperTokenV1Library for ISuperToken;

    address private immutable _receiver;

    constructor(ISuperfluid host, address receiver) {
        _receiver = receiver;
        uint256 configWord = SuperAppDefinitions.APP_LEVEL_FINAL
            | SuperAppDefinitions.BEFORE_AGREEMENT_CREATED_NOOP
            | SuperAppDefinitions.BEFORE_AGREEMENT_UPDATED_NOOP
            | SuperAppDefinitions.AFTER_AGREEMENT_UPDATED_NOOP
            | SuperAppDefinitions.BEFORE_AGREEMENT_TERMINATED_NOOP
            | SuperAppDefinitions.AFTER_AGREEMENT_TERMINATED_NOOP;
        host.registerApp(configWord);
    }

    function afterAgreementCreated(
        ISuperToken superToken,
        address,
        bytes32,
        bytes calldata,
        bytes calldata,
        bytes calldata ctx
    ) external override returns (bytes memory) {
        return superToken.createFlowWithCtx(_receiver, 1e18, ctx);
    }
}

/// @dev Legitimate zero-balance relay app that uses app credit on create and cleans up on termination.
contract RelaySuperApp is CFASuperAppBase {
    using SuperTokenV1Library for ISuperToken;

    address private immutable _receiver;

    constructor(ISuperfluid host, address receiver) CFASuperAppBase(host) {
        _receiver = receiver;
        selfRegister(true, false, true);
    }

    function onFlowCreated(ISuperToken token, address, int96 flowRate, bytes calldata ctx)
        internal
        override
        returns (bytes memory)
    {
        return token.createFlowWithCtx(_receiver, flowRate, ctx);
    }

    function onInFlowDeleted(ISuperToken token, address, int96, uint256, bytes calldata ctx)
        internal
        override
        returns (bytes memory)
    {
        return token.deleteFlowWithCtx(address(this), _receiver, ctx);
    }
}

/// @dev Attempts to resize an existing outgoing flow beyond available balance on termination.
contract UnfundedUpdateTerminationSuperApp is CFASuperAppBase {
    using SuperTokenV1Library for ISuperToken;

    address private immutable _receiver;

    constructor(ISuperfluid host, address receiver) CFASuperAppBase(host) {
        _receiver = receiver;
        selfRegister(false, false, true);
    }

    function onInFlowDeleted(ISuperToken token, address, int96, uint256, bytes calldata ctx)
        internal
        override
        returns (bytes memory)
    {
        return token.updateFlowWithCtx(_receiver, 1e18, ctx);
    }
}

/// @dev Relays incoming flows with configurable multipliers on create and update to test credit overuse.
contract ExcessiveCreditSuperApp is CFASuperAppBase {
    using SuperTokenV1Library for ISuperToken;

    address private immutable _receiver;
    int96 private immutable _createMultiplier;
    int96 private immutable _updateMultiplier;

    constructor(
        ISuperfluid host,
        address receiver,
        int96 createMultiplier,
        int96 updateMultiplier
    ) CFASuperAppBase(host) {
        _receiver = receiver;
        _createMultiplier = createMultiplier;
        _updateMultiplier = updateMultiplier;
        selfRegister(true, true, false);
    }

    function onFlowCreated(ISuperToken token, address, int96 flowRate, bytes calldata ctx)
        internal
        override
        returns (bytes memory)
    {
        return token.createFlowWithCtx(_receiver, flowRate * _createMultiplier, ctx);
    }

    function onFlowUpdated(ISuperToken token, address, int96 flowRate, int96, uint256, bytes calldata ctx)
        internal
        override
        returns (bytes memory)
    {
        return token.updateFlowWithCtx(_receiver, flowRate * _updateMultiplier, ctx);
    }
}

/// @dev Acquires app credit via relay on create, then attempts an unfunded new flow on termination.
contract OwedDepositTerminationSuperApp is CFASuperAppBase {
    using SuperTokenV1Library for ISuperToken;

    address private immutable _relayReceiver;
    address private immutable _exploitReceiver;

    constructor(ISuperfluid host, address relayReceiver, address exploitReceiver) CFASuperAppBase(host) {
        _relayReceiver = relayReceiver;
        _exploitReceiver = exploitReceiver;
        selfRegister(true, false, true);
    }

    function onFlowCreated(ISuperToken token, address, int96 flowRate, bytes calldata ctx)
        internal
        override
        returns (bytes memory)
    {
        return token.createFlowWithCtx(_relayReceiver, flowRate, ctx);
    }

    function onInFlowDeleted(ISuperToken token, address, int96, uint256, bytes calldata ctx)
        internal
        override
        returns (bytes memory)
    {
        return token.createFlowWithCtx(_exploitReceiver, 1e18, ctx);
    }
}

/// @dev Updates a third-party ACL flow alongside an app-owned relay inside onFlowCreated.
contract OperatorUpdateAndRelaySuperApp is CFASuperAppBase {
    using SuperTokenV1Library for ISuperToken;

    address private immutable _flowSender;
    address private immutable _opReceiver;
    int96 private immutable _opNewRate;
    address private immutable _relayReceiver;

    constructor(
        ISuperfluid host,
        address flowSender,
        address opReceiver,
        int96 opNewRate,
        address relayReceiver
    ) CFASuperAppBase(host) {
        _flowSender = flowSender;
        _opReceiver = opReceiver;
        _opNewRate = opNewRate;
        _relayReceiver = relayReceiver;
        selfRegister(true, false, false);
    }

    function onFlowCreated(ISuperToken token, address, int96 flowRate, bytes calldata ctx)
        internal
        override
        returns (bytes memory)
    {
        bytes memory newCtx = token.updateFlowFromWithCtx(_flowSender, _opReceiver, _opNewRate, ctx);
        return token.createFlowWithCtx(_relayReceiver, flowRate, newCtx);
    }
}

/// @dev Regression tests for callback solvency enforcement in ConstantFlowAgreementV1.
contract CFATerminationCallbackSolvencyTest is FoundrySuperfluidTester {
    using SuperTokenV1Library for ISuperToken;

    constructor() FoundrySuperfluidTester(3) { }

    function testTerminationCannotCreateUnfundedOutflow() public {
        UnfundedTerminationSuperApp app = new UnfundedTerminationSuperApp(sf.host, bob);
        assertTrue(sf.host.isApp(ISuperApp(address(app))), "app must be registered");
        assertEq(superToken.balanceOf(address(app)), 0, "app has no funds for an outgoing buffer");

        vm.startPrank(alice);
        superToken.createFlow(address(app), 1);
        superToken.deleteFlow(alice, address(app));
        vm.stopPrank();

        assertEq(superToken.getFlowRate(alice, address(app)), 0, "termination must close the incoming flow");
        assertEq(superToken.getFlowRate(address(app), bob), 0, "termination left an unfunded outgoing flow");
        assertTrue(sf.host.isAppJailed(app), "app should be jailed after reverting termination callback");
    }

    function testOutFlowTerminationCannotCreateUnfundedOutflow() public {
        UnfundedTerminationSuperApp app = new UnfundedTerminationSuperApp(sf.host, bob);

        // Fund app with enough for a tiny 1 wei/s flow to carol, far less than a 1e18 wei/s buffer.
        vm.startPrank(alice);
        superToken.transfer(address(app), 1e18);
        vm.stopPrank();

        vm.startPrank(address(app));
        superToken.createFlow(carol, 1);
        vm.stopPrank();

        // Receiver deletes the outgoing flow, invoking app's onOutFlowDeleted termination callback.
        vm.startPrank(carol);
        superToken.deleteFlow(address(app), carol);
        vm.stopPrank();

        assertEq(superToken.getFlowRate(address(app), carol), 0, "receiver deletion must close the flow");
        assertEq(superToken.getFlowRate(address(app), bob), 0, "onOutFlowDeleted left an unfunded outgoing flow");
        assertTrue(sf.host.isAppJailed(app), "app should be jailed after reverting onOutFlowDeleted");
    }

    function testCreateCallbackCannotCreateUnfundedOperatorOutflow() public {
        address unfundedBurner = makeAddr("unfundedBurner");
        assertEq(superToken.balanceOf(unfundedBurner), 0, "burner has no funds");

        UnfundedOperatorCreateSuperApp app = new UnfundedOperatorCreateSuperApp(sf.host, unfundedBurner, bob);

        vm.startPrank(unfundedBurner);
        superToken.setFlowPermissions(address(app), true, true, true, type(int96).max);
        vm.stopPrank();

        vm.startPrank(alice);
        vm.expectRevert(IConstantFlowAgreementV1.CFA_INSUFFICIENT_BALANCE.selector);
        superToken.createFlow(address(app), 1);
        vm.stopPrank();

        assertEq(superToken.getFlowRate(unfundedBurner, bob), 0, "operator callback must not leave unfunded flow");
    }

    function testIDACallbackCannotCreateUnfundedOutflow() public {
        UnfundedIDACallbackSuperApp app = new UnfundedIDACallbackSuperApp(sf.host, bob);

        vm.prank(address(app));
        sf.host.callAgreement(sf.ida, abi.encodeCall(sf.ida.createIndex, (superToken, 0, "")), "");

        vm.prank(alice);
        vm.expectRevert(IConstantFlowAgreementV1.CFA_INSUFFICIENT_BALANCE.selector);
        sf.host.callAgreement(
            sf.ida,
            abi.encodeCall(sf.ida.approveSubscription, (superToken, address(app), 0, "")),
            ""
        );

        assertEq(superToken.getFlowRate(address(app), bob), 0, "IDA callback must not leave unfunded flow");
    }

    function testAppCreditRelayAndTerminationCleanupStillWork() public {
        RelaySuperApp app = new RelaySuperApp(sf.host, bob);
        assertEq(superToken.balanceOf(address(app)), 0, "relay app starts with zero balance");

        int96 rate = 1e12;
        vm.startPrank(alice);
        superToken.createFlow(address(app), rate);
        assertEq(superToken.getFlowRate(alice, address(app)), rate);
        assertEq(superToken.getFlowRate(address(app), bob), rate);

        superToken.deleteFlow(alice, address(app));
        vm.stopPrank();

        assertEq(superToken.getFlowRate(alice, address(app)), 0);
        assertEq(superToken.getFlowRate(address(app), bob), 0);
        assertFalse(sf.host.isAppJailed(app), "legitimate relay app should not be jailed");
    }

    function testTerminationCannotResizeOutflowBeyondAvailableBalance() public {
        UnfundedUpdateTerminationSuperApp app = new UnfundedUpdateTerminationSuperApp(sf.host, bob);
        int96 initialRate = 1e9;

        vm.prank(alice);
        superToken.transfer(address(app), 1e18);

        vm.startPrank(address(app));
        superToken.createFlow(bob, initialRate);
        vm.stopPrank();

        (, uint256 initialDeposit,,) = superToken.realtimeBalanceOfNow(address(app));
        assertGt(initialDeposit, 0, "initial outflow must lock a deposit");

        vm.startPrank(alice);
        superToken.createFlow(address(app), 1);
        superToken.deleteFlow(alice, address(app));
        vm.stopPrank();

        assertEq(superToken.getFlowRate(alice, address(app)), 0, "incoming termination must succeed");
        assertEq(superToken.getFlowRate(address(app), bob), initialRate, "unfunded resize must roll back");
        assertTrue(sf.host.isAppJailed(app), "app should be jailed after reverting termination update");

        (int256 avail, uint256 deposit, uint256 owedDeposit,) = superToken.realtimeBalanceOfNow(address(app));
        assertGe(avail, 0, "app must remain solvent");
        assertEq(deposit, initialDeposit, "aggregate deposit must match preserved outflow");
        assertEq(owedDeposit, 0, "owedDeposit must be zero after termination");
    }

    function testCreateCallbackCannotExceedGrantedCreditWithoutOwnFunds() public {
        ExcessiveCreditSuperApp app = new ExcessiveCreditSuperApp(sf.host, bob, 2, 1);
        assertEq(superToken.balanceOf(address(app)), 0, "app starts with zero balance");

        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(
                ISuperfluid.APP_RULE.selector,
                SuperAppDefinitions.APP_RULE_NO_CRITICAL_RECEIVER_ACCOUNT
            )
        );
        sf.host.callAgreement(sf.cfa, abi.encodeCall(sf.cfa.createFlow, (superToken, address(app), 1e12, "")), "");

        assertEq(superToken.getFlowRate(alice, address(app)), 0, "incoming flow must revert");
        assertEq(superToken.getFlowRate(address(app), bob), 0, "outgoing flow must revert");
        (, uint256 deposit, uint256 owedDeposit,) = superToken.realtimeBalanceOfNow(address(app));
        assertEq(deposit, 0, "deposit must remain zero");
        assertEq(owedDeposit, 0, "owedDeposit must remain zero");
    }

    function testUpdateCallbackCannotExceedGrantedCreditWithoutOwnFunds() public {
        ExcessiveCreditSuperApp app = new ExcessiveCreditSuperApp(sf.host, bob, 1, 10);
        int96 initialRate = 1e12;

        vm.startPrank(alice);
        superToken.createFlow(address(app), initialRate);
        vm.stopPrank();

        (, uint256 depositBefore, uint256 owedBefore,) = superToken.realtimeBalanceOfNow(address(app));
        assertEq(depositBefore, owedBefore, "zero-balance relay must be fully credit-backed");

        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(
                ISuperfluid.APP_RULE.selector,
                SuperAppDefinitions.APP_RULE_NO_CRITICAL_RECEIVER_ACCOUNT
            )
        );
        sf.host.callAgreement(
            sf.cfa,
            abi.encodeCall(sf.cfa.updateFlow, (superToken, address(app), initialRate * 2, "")),
            ""
        );

        assertEq(superToken.getFlowRate(alice, address(app)), initialRate, "incoming flow must be restored");
        assertEq(superToken.getFlowRate(address(app), bob), initialRate, "outgoing flow must be restored");
        (, uint256 depositAfter, uint256 owedAfter,) = superToken.realtimeBalanceOfNow(address(app));
        assertEq(depositAfter, depositBefore, "deposit must be restored");
        assertEq(owedAfter, owedBefore, "owedDeposit must be restored");
    }

    function testTerminationWithPreExistingOwedDepositBoundsDamage() public {
        OwedDepositTerminationSuperApp app = new OwedDepositTerminationSuperApp(sf.host, bob, carol);
        int96 relayRate = 1e12;

        vm.startPrank(alice);
        superToken.createFlow(address(app), relayRate);
        vm.stopPrank();

        (, uint256 appDepositBefore, uint256 appOwedBefore,) = superToken.realtimeBalanceOfNow(address(app));
        assertGt(appOwedBefore, 0, "relay must hold pre-existing owedDeposit");
        assertEq(appDepositBefore, appOwedBefore, "relay deposit equals owedDeposit");

        (int256 aliceAvailBefore, uint256 aliceDepositBefore,,) = superToken.realtimeBalanceOfNow(alice);
        int256 aliceTotalBefore = aliceAvailBefore + int256(aliceDepositBefore);

        vm.startPrank(alice);
        superToken.deleteFlow(alice, address(app));
        vm.stopPrank();

        assertEq(superToken.getFlowRate(alice, address(app)), 0, "incoming flow must close");
        assertEq(superToken.getFlowRate(address(app), carol), 0, "unfunded 1e18 outflow must roll back");
        assertEq(superToken.getFlowRate(address(app), bob), relayRate, "original relay outflow remains");
        assertTrue(sf.host.isAppJailed(app), "app must be jailed");

        (int256 appAvailAfter, uint256 appDepositAfter, uint256 appOwedAfter,) =
            superToken.realtimeBalanceOfNow(address(app));
        assertEq(appOwedAfter, 0, "owedDeposit must be cleared");
        assertEq(appDepositAfter, appDepositBefore, "remaining deposit matches original relay");
        assertEq(appAvailAfter, 0, "damage settlement restores app available balance to zero");

        (int256 aliceAvailAfter, uint256 aliceDepositAfter,,) = superToken.realtimeBalanceOfNow(alice);
        int256 aliceTotalAfter = aliceAvailAfter + int256(aliceDepositAfter);
        assertEq(
            aliceTotalBefore - aliceTotalAfter,
            int256(appOwedBefore),
            "sender damage must be bounded by prior owedDeposit"
        );
    }

    function testCreateCallbackACLOperatorUpdateFundingAndCreditIsolation() public {
        address thirdParty = makeAddr("thirdParty");
        uint256 tinyDeposit = sf.cfa.getDepositRequiredForFlowRate(superToken, 1);

        // Part A: unfunded third-party ACL resize inside credit-bearing onFlowCreated must revert.
        vm.prank(alice);
        superToken.transfer(thirdParty, tinyDeposit);

        OperatorUpdateAndRelaySuperApp unfundedOpApp =
            new OperatorUpdateAndRelaySuperApp(sf.host, thirdParty, carol, 1e18, bob);

        vm.startPrank(thirdParty);
        superToken.createFlow(carol, 1);
        superToken.setFlowPermissions(address(unfundedOpApp), true, true, true, type(int96).max);
        vm.stopPrank();

        vm.prank(alice);
        vm.expectRevert(IConstantFlowAgreementV1.CFA_INSUFFICIENT_BALANCE.selector);
        sf.host.callAgreement(
            sf.cfa,
            abi.encodeCall(sf.cfa.createFlow, (superToken, address(unfundedOpApp), 1e12, "")),
            ""
        );

        assertEq(superToken.getFlowRate(thirdParty, carol), 1, "third-party flow must remain unchanged");
        assertEq(superToken.getFlowRate(alice, address(unfundedOpApp)), 0, "incoming flow must revert");
        assertEq(superToken.getFlowRate(address(unfundedOpApp), bob), 0, "relay flow must revert");

        // Part B: funded third-party ACL resize succeeds without leaking into app's credit usage.
        int96 opNewRate = 2e12;
        int96 relayRate = 1e12;
        vm.prank(alice);
        superToken.transfer(thirdParty, 1e20);

        OperatorUpdateAndRelaySuperApp fundedOpApp =
            new OperatorUpdateAndRelaySuperApp(sf.host, thirdParty, carol, opNewRate, bob);

        vm.startPrank(thirdParty);
        superToken.setFlowPermissions(address(fundedOpApp), true, true, true, type(int96).max);
        vm.stopPrank();

        vm.startPrank(alice);
        superToken.createFlow(address(fundedOpApp), relayRate);
        vm.stopPrank();

        assertEq(superToken.getFlowRate(thirdParty, carol), opNewRate, "funded ACL update must succeed");
        assertEq(superToken.getFlowRate(address(fundedOpApp), bob), relayRate, "app relay must succeed");
        assertFalse(sf.host.isAppJailed(fundedOpApp), "funded callback app must not be jailed");

        (int256 thirdPartyAvail, uint256 thirdPartyDeposit,,) = superToken.realtimeBalanceOfNow(thirdParty);
        assertGe(thirdPartyAvail, 0, "thirdParty must fund its own deposit");
        assertEq(
            thirdPartyDeposit,
            sf.cfa.getDepositRequiredForFlowRate(superToken, opNewRate),
            "thirdParty deposit matches resized flow"
        );

        (, uint256 appDeposit, uint256 appOwedDeposit,) = superToken.realtimeBalanceOfNow(address(fundedOpApp));
        uint256 expectedRelayDeposit = sf.cfa.getDepositRequiredForFlowRate(superToken, relayRate);
        assertEq(appDeposit, expectedRelayDeposit, "app deposit matches relay only");
        assertEq(
            appOwedDeposit,
            expectedRelayDeposit,
            "third-party ACL deposit delta must not leak into app owedDeposit"
        );
    }
}
