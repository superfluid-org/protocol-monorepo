// SPDX-License-Identifier: AGPLv3
pragma solidity ^0.8.23;

import { SafeCast } from "@openzeppelin-v5/contracts/utils/math/SafeCast.sol";
import { FoundrySuperfluidTester } from "../FoundrySuperfluidTester.t.sol";
import {
    ISuperfluid,
    ISuperToken,
    SuperfluidGovernanceConfigs
} from "../../../contracts/interfaces/superfluid/ISuperfluid.sol";
import { ConstantFlowAgreementV1 } from "../../../contracts/agreements/ConstantFlowAgreementV1.sol";
import { CFASuperAppBase } from "../../../contracts/apps/CFASuperAppBase.sol";
import { SuperTokenV1Library } from "../../../contracts/apps/SuperTokenV1Library.sol";

/// @dev Exposes internal _encodeFlowData / _decodeFlowData for boundary testing.
contract CFAFlowDataEncodingHarness is ConstantFlowAgreementV1 {
    constructor() ConstantFlowAgreementV1(ISuperfluid(address(0))) { }

    function encodeFlowData(FlowData memory flowData) external pure returns (uint256 wordA) {
        return uint256(_encodeFlowData(flowData)[0]);
    }

    function decodeFlowData(uint256 wordA) external pure returns (bool exist, FlowData memory flowData) {
        return _decodeFlowData(wordA);
    }
}

/// @dev Attempts to overflow account deposit >= 2^96 inside a positive-credit create callback.
contract DepositOverflowCreateSuperApp is CFASuperAppBase {
    using SuperTokenV1Library for ISuperToken;

    address private immutable _receiver1;
    address private immutable _receiver2;
    int96 private immutable _flowRate;

    constructor(ISuperfluid host, address receiver1, address receiver2, int96 flowRate) CFASuperAppBase(host) {
        _receiver1 = receiver1;
        _receiver2 = receiver2;
        _flowRate = flowRate;
        selfRegister(true, false, false);
    }

    function onFlowCreated(ISuperToken token, address, int96, bytes calldata ctx)
        internal
        override
        returns (bytes memory)
    {
        bytes memory newCtx = token.createFlowWithCtx(_receiver1, _flowRate, ctx);
        return token.createFlowWithCtx(_receiver2, _flowRate, newCtx);
    }
}

/// @dev Regression tests for 64-bit shifted deposit/owedDeposit bounds in ConstantFlowAgreementV1._encodeFlowData.
contract CFADepositEncodingOverflowTest is FoundrySuperfluidTester {
    using SuperTokenV1Library for ISuperToken;

    uint256 private constant MAX_ENCODABLE_DEPOSIT = uint256(type(uint64).max) << 32;
    uint256 private constant OVERFLOW_DEPOSIT = uint256(1) << 96;

    constructor() FoundrySuperfluidTester(3) { }

    function testCreateCallbackCannotOverflowEncodedDeposit() public {
        uint256 pppConfig = sf.governance.getConfigAsUint256(
            sf.host,
            superToken,
            SuperfluidGovernanceConfigs.CFAV1_PPP_CONFIG_KEY
        );
        (uint256 liquidationPeriod,) = SuperfluidGovernanceConfigs.decodePPPConfig(pppConfig);
        int96 maxSingleFlowRate = int96(int256(uint256(uint96(type(int96).max)) / liquidationPeriod));
        assertEq(
            sf.cfa.getDepositRequiredForFlowRate(superToken, maxSingleFlowRate),
            uint256(1) << 95,
            "single flow deposit must equal 2^95 so two flows reach 2^96"
        );

        DepositOverflowCreateSuperApp app =
            new DepositOverflowCreateSuperApp(sf.host, bob, carol, maxSingleFlowRate);
        assertEq(superToken.balanceOf(address(app)), 0, "app starts with zero balance");

        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(SafeCast.SafeCastOverflowedUintDowncast.selector, 64, uint256(1) << 64)
        );
        sf.host.callAgreement(sf.cfa, abi.encodeCall(sf.cfa.createFlow, (superToken, address(app), 1, "")), "");

        assertEq(superToken.getFlowRate(alice, address(app)), 0, "incoming flow must revert");
        assertEq(superToken.getFlowRate(address(app), bob), 0, "first outgoing flow must revert");
        assertEq(superToken.getFlowRate(address(app), carol), 0, "second outgoing flow must revert");
        assertFalse(sf.host.isAppJailed(app), "reverted createFlow must not jail app");
    }

    function testEncodeFlowDataBoundsDeposit() public {
        CFAFlowDataEncodingHarness harness = new CFAFlowDataEncodingHarness();

        ConstantFlowAgreementV1.FlowData memory maxData = ConstantFlowAgreementV1.FlowData({
            timestamp: 123456789,
            flowRate: -42,
            deposit: MAX_ENCODABLE_DEPOSIT,
            owedDeposit: 0
        });
        uint256 wordA = harness.encodeFlowData(maxData);
        (bool exist, ConstantFlowAgreementV1.FlowData memory decoded) = harness.decodeFlowData(wordA);
        assertTrue(exist);
        assertEq(decoded.timestamp, maxData.timestamp);
        assertEq(decoded.flowRate, maxData.flowRate);
        assertEq(decoded.deposit, maxData.deposit);
        assertEq(decoded.owedDeposit, 0);

        ConstantFlowAgreementV1.FlowData memory overflowData = ConstantFlowAgreementV1.FlowData({
            timestamp: 123456789,
            flowRate: -42,
            deposit: OVERFLOW_DEPOSIT,
            owedDeposit: 0
        });
        vm.expectRevert(
            abi.encodeWithSelector(SafeCast.SafeCastOverflowedUintDowncast.selector, 64, uint256(1) << 64)
        );
        harness.encodeFlowData(overflowData);
    }

    function testEncodeFlowDataBoundsOwedDeposit() public {
        CFAFlowDataEncodingHarness harness = new CFAFlowDataEncodingHarness();

        ConstantFlowAgreementV1.FlowData memory maxData = ConstantFlowAgreementV1.FlowData({
            timestamp: 123456789,
            flowRate: 42,
            deposit: 0,
            owedDeposit: MAX_ENCODABLE_DEPOSIT
        });
        uint256 wordA = harness.encodeFlowData(maxData);
        (bool exist, ConstantFlowAgreementV1.FlowData memory decoded) = harness.decodeFlowData(wordA);
        assertTrue(exist);
        assertEq(decoded.timestamp, maxData.timestamp);
        assertEq(decoded.flowRate, maxData.flowRate);
        assertEq(decoded.deposit, 0);
        assertEq(decoded.owedDeposit, maxData.owedDeposit);

        ConstantFlowAgreementV1.FlowData memory overflowData = ConstantFlowAgreementV1.FlowData({
            timestamp: 123456789,
            flowRate: 42,
            deposit: 0,
            owedDeposit: OVERFLOW_DEPOSIT
        });
        vm.expectRevert(
            abi.encodeWithSelector(SafeCast.SafeCastOverflowedUintDowncast.selector, 64, uint256(1) << 64)
        );
        harness.encodeFlowData(overflowData);
    }
}
