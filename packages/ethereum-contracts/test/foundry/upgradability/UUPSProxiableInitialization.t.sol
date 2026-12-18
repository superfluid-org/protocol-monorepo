// SPDX-License-Identifier: AGPLv3
pragma solidity ^0.8.23;

import { Test } from "forge-std/Test.sol";
import { BeaconProxy } from "@openzeppelin-v5/contracts/proxy/beacon/BeaconProxy.sol";
import { Superfluid } from "../../../contracts/superfluid/Superfluid.sol";
import { SuperToken } from "../../../contracts/superfluid/SuperToken.sol";
import { SuperTokenFactory } from "../../../contracts/superfluid/SuperTokenFactory.sol";
import { SuperfluidGovernanceII } from "../../../contracts/gov/SuperfluidGovernanceII.sol";
import { ConstantFlowAgreementV1 } from "../../../contracts/agreements/ConstantFlowAgreementV1.sol";
import { InstantDistributionAgreementV1 } from "../../../contracts/agreements/InstantDistributionAgreementV1.sol";
import { GeneralDistributionAgreementV1 } from "../../../contracts/agreements/gdav1/GeneralDistributionAgreementV1.sol";
import { SuperfluidPool } from "../../../contracts/agreements/gdav1/SuperfluidPool.sol";
import { SuperfluidPoolPlaceholder } from "../../../contracts/agreements/gdav1/SuperfluidPoolPlaceholder.sol";
import { PoolAdminNFT } from "../../../contracts/agreements/gdav1/PoolAdminNFT.sol";
import { UUPSProxy } from "../../../contracts/upgradability/UUPSProxy.sol";
import { UUPSProxiable } from "../../../contracts/upgradability/UUPSProxiable.sol";
import { SuperfluidUpgradeableBeacon } from "../../../contracts/upgradability/SuperfluidUpgradeableBeacon.sol";
import {
    ISuperfluid,
    ISuperfluidGovernance,
    ISuperfluidToken,
    ISuperAgreement,
    ISuperToken,
    ISuperTokenFactory,
    IERC20,
    IPoolAdminNFT
} from "../../../contracts/interfaces/superfluid/ISuperfluid.sol";
import { IPoolMemberNFT } from "../../../contracts/superfluid/SuperToken.sol";
import { IGeneralDistributionAgreementV1 } from
    "../../../contracts/interfaces/agreements/gdav1/IGeneralDistributionAgreementV1.sol";

/// @dev Mirrors the pre-PR deployed SuperfluidGovernanceBase.updateContracts() sequence,
///      which unconditionally calls castrate() on new Host and Agreement logic contracts.
contract LegacyCastratingGovernanceMock is SuperfluidGovernanceII {
    function legacyUpdateContracts(
        ISuperfluid host,
        address hostNewLogic,
        address[] calldata agreementClassNewLogics,
        address superTokenFactoryNewLogic
    ) external {
        if (hostNewLogic != address(0)) {
            UUPSProxiable(address(host)).updateCode(hostNewLogic);
            UUPSProxiable(hostNewLogic).castrate();
        }
        for (uint256 i = 0; i < agreementClassNewLogics.length; ++i) {
            host.updateAgreementClass(ISuperAgreement(agreementClassNewLogics[i]));
            UUPSProxiable(agreementClassNewLogics[i]).castrate();
        }
        if (superTokenFactoryNewLogic != address(0)) {
            host.updateSuperTokenFactory(ISuperTokenFactory(superTokenFactoryNewLogic));
            // solhint-disable-next-line no-empty-blocks
            try UUPSProxiable(superTokenFactoryNewLogic).castrate() {}
            // solhint-disable-next-line no-empty-blocks
            catch {}
        }
    }
}

contract UUPSProxiableInitializationTest is Test {
    address private constant ATTACKER = address(0xBEEF);

    Superfluid private _host;
    SuperfluidGovernanceII private _governance;

    function setUp() public {
        _governance = new SuperfluidGovernanceII();
        UUPSProxy proxy = new UUPSProxy();
        proxy.initializeProxy(address(_newHost(false)));
        _host = Superfluid(address(proxy));
        _host.initialize(_governance);
    }

    function testHostLogicIsLockedInConstructorAndUpgradeable() public {
        Superfluid newLogic = _newHost(false);

        vm.expectRevert("Initializable: contract is already initialized");
        vm.prank(ATTACKER);
        newLogic.initialize(ISuperfluidGovernance(ATTACKER));

        // Deprecated castrate() is a no-op so legacy governance updateContracts() still succeeds.
        vm.prank(ATTACKER);
        newLogic.castrate();

        _governance.updateContracts(_host, address(newLogic), new address[](0), address(0), address(0));
        assertEq(_host.getCodeAddress(), address(newLogic));
        assertEq(address(_host.getGovernance()), address(_governance));

        newLogic.castrate();
        vm.expectRevert("Initializable: contract is already initialized");
        newLogic.initialize(ISuperfluidGovernance(ATTACKER));
    }

    function testNonUpgradableHostRegistersLockedFactoryWithoutProxy() public {
        Superfluid nonUpgradableHost = _newHost(true);
        nonUpgradableHost.initialize(_governance);
        assertEq(address(nonUpgradableHost.getGovernance()), address(_governance));

        SuperToken tokenLogic = new SuperToken(nonUpgradableHost, IPoolAdminNFT(address(0)));
        SuperTokenFactory factory = new SuperTokenFactory(
            nonUpgradableHost, tokenLogic, IPoolAdminNFT(address(0)), IPoolMemberNFT(address(0))
        );
        vm.expectRevert("Initializable: contract is already initialized");
        factory.initialize();

        _governance.updateContracts(nonUpgradableHost, address(0), new address[](0), address(factory), address(0));
        assertEq(address(nonUpgradableHost.getSuperTokenFactory()), address(factory));
        assertEq(nonUpgradableHost.getSuperTokenFactoryLogic(), address(factory));
    }

    function testSuperTokenAndFactoryLogicsAreLockedInConstructor() public {
        SuperToken tokenLogic = new SuperToken(_host, IPoolAdminNFT(address(0)));
        vm.expectRevert("Initializable: contract is already initialized");
        tokenLogic.initialize(IERC20(address(0)), 18, "Bad", "BAD");
        vm.expectRevert("Initializable: contract is already initialized");
        tokenLogic.initializeWithAdmin(IERC20(address(0)), 18, "Bad", "BAD", ATTACKER);
        tokenLogic.castrate();

        SuperTokenFactory factoryLogic = new SuperTokenFactory(
            _host, tokenLogic, IPoolAdminNFT(address(0)), IPoolMemberNFT(address(0))
        );
        vm.expectRevert("Initializable: contract is already initialized");
        factoryLogic.initialize();
        factoryLogic.castrate();

        // Proxy backed by locked factory logic initializes cleanly.
        UUPSProxy factoryProxy = new UUPSProxy();
        factoryProxy.initializeProxy(address(factoryLogic));
        SuperTokenFactory(address(factoryProxy)).initialize();
    }

    function testAgreementsAreLockedInConstructorAndIdempotentlyCastratable() public {
        ConstantFlowAgreementV1 cfa = new ConstantFlowAgreementV1(_host);
        InstantDistributionAgreementV1 ida = new InstantDistributionAgreementV1(_host, true, 256);
        SuperfluidPoolPlaceholder placeholder = new SuperfluidPoolPlaceholder();
        SuperfluidUpgradeableBeacon beacon = new SuperfluidUpgradeableBeacon(address(placeholder));
        GeneralDistributionAgreementV1 gda = new GeneralDistributionAgreementV1(_host, beacon);

        assertEq(_initializedVersion(address(cfa)), type(uint8).max);
        assertEq(_initializedVersion(address(ida)), type(uint8).max);
        assertEq(_initializedVersion(address(gda)), type(uint8).max);
        assertEq(_initializedVersion(address(placeholder)), type(uint8).max);

        cfa.castrate();
        ida.castrate();
        gda.castrate();
    }

    function testPoolNFTsAndSuperfluidPoolLogicsAreLockedInConstructor() public {
        SuperfluidPoolPlaceholder placeholder = new SuperfluidPoolPlaceholder();
        SuperfluidUpgradeableBeacon beacon = new SuperfluidUpgradeableBeacon(address(placeholder));
        GeneralDistributionAgreementV1 gda = new GeneralDistributionAgreementV1(_host, beacon);

        PoolAdminNFT adminNftLogic = new PoolAdminNFT(_host, IGeneralDistributionAgreementV1(address(gda)));
        SuperfluidPool poolLogic = new SuperfluidPool(gda);

        vm.expectRevert("Initializable: contract is already initialized");
        adminNftLogic.initialize("Bad", "BAD");
        vm.expectRevert("Initializable: contract is already initialized");
        poolLogic.initialize(ATTACKER, ISuperfluidToken(address(1)), false, false, "Bad", "BAD", 18);

        // Deprecated UUPSProxiable.castrate() remains a no-op; BeaconProxiable removed castrate().
        adminNftLogic.castrate();
        assertEq(_initializedVersion(address(poolLogic)), type(uint8).max);

        // Proxies initialize cleanly.
        UUPSProxy nftProxy = new UUPSProxy();
        nftProxy.initializeProxy(address(adminNftLogic));
        PoolAdminNFT(address(nftProxy)).initialize("Pool Admin NFT", "PA");
        assertEq(PoolAdminNFT(address(nftProxy)).name(), "Pool Admin NFT");

        beacon.upgradeTo(address(poolLogic));
        BeaconProxy poolProxy = new BeaconProxy(address(beacon), "");
        SuperfluidPool(address(poolProxy))
            .initialize(address(this), ISuperfluidToken(address(1)), false, false, "Pool", "PL", 18);
        assertEq(SuperfluidPool(address(poolProxy)).admin(), address(this));
    }

    function testGovernanceIILogicIsLockedInConstructor() public {
        // SuperfluidGovernanceII inherits Ownable first (20 bytes in slot 0), so
        // Initializable._initialized packs into byte 20 of slot 0.
        uint8 version = uint8(uint256(vm.load(address(_governance), bytes32(0))) >> 160);
        assertEq(version, type(uint8).max);
        _governance.castrate();
    }

    function testDeprecatedCastrateIsNoOpOnUninitializedAndInitializedProxy() public {
        // Calling deprecated castrate() on an uninitialized proxy must not lock or brick it.
        UUPSProxy freshProxy = new UUPSProxy();
        freshProxy.initializeProxy(address(_newHost(false)));
        Superfluid freshHost = Superfluid(address(freshProxy));
        vm.prank(ATTACKER);
        freshHost.castrate();
        freshHost.initialize(_governance);
        assertEq(address(freshHost.getGovernance()), address(_governance));

        // Calling castrate() on an already-initialized proxy is also a harmless no-op.
        vm.prank(ATTACKER);
        _host.castrate();
        assertEq(address(_host.getGovernance()), address(_governance));
    }

    function testFactoryConstructorLocksRegardlessOfHost() public {
        SuperToken tokenLogic = new SuperToken(_host, IPoolAdminNFT(address(0)));

        // Constructor never calls host, so unconfigured proxies or address(0) deploy cleanly and stay locked.
        UUPSProxy unconfiguredProxy = new UUPSProxy();
        SuperTokenFactory factory1 = new SuperTokenFactory(
            ISuperfluid(address(unconfiguredProxy)), tokenLogic, IPoolAdminNFT(address(0)), IPoolMemberNFT(address(0))
        );
        vm.expectRevert("Initializable: contract is already initialized");
        factory1.initialize();

        SuperTokenFactory factory2 = new SuperTokenFactory(
            ISuperfluid(address(0)), tokenLogic, IPoolAdminNFT(address(0)), IPoolMemberNFT(address(0))
        );
        vm.expectRevert("Initializable: contract is already initialized");
        factory2.initialize();
    }

    function testLegacyGovernanceCallingCastrateUpgradesHostAndAgreements() public {
        LegacyCastratingGovernanceMock legacyGov = new LegacyCastratingGovernanceMock();
        UUPSProxy hostProxy = new UUPSProxy();
        hostProxy.initializeProxy(address(_newHost(false)));
        Superfluid host = Superfluid(address(hostProxy));
        host.initialize(legacyGov);

        ConstantFlowAgreementV1 initialCfa = new ConstantFlowAgreementV1(host);
        legacyGov.registerAgreementClass(host, address(initialCfa));

        Superfluid hostNewLogic = _newHost(false);
        ConstantFlowAgreementV1 cfaNewLogic = new ConstantFlowAgreementV1(host);
        SuperToken tokenLogic = new SuperToken(host, IPoolAdminNFT(address(0)));
        SuperTokenFactory factoryNewLogic = new SuperTokenFactory(
            host, tokenLogic, IPoolAdminNFT(address(0)), IPoolMemberNFT(address(0))
        );

        address[] memory agreements = new address[](1);
        agreements[0] = address(cfaNewLogic);

        legacyGov.legacyUpdateContracts(host, address(hostNewLogic), agreements, address(factoryNewLogic));
        assertEq(host.getCodeAddress(), address(hostNewLogic));
        assertEq(
            UUPSProxiable(address(host.getAgreementClass(cfaNewLogic.agreementType()))).getCodeAddress(),
            address(cfaNewLogic)
        );
        assertEq(UUPSProxiable(address(host.getSuperTokenFactory())).getCodeAddress(), address(factoryNewLogic));
    }

    function _newHost(bool nonUpgradable) private returns (Superfluid) {
        return new Superfluid(nonUpgradable, true, 12_000_000, address(0), address(0), address(0));
    }

    function _initializedVersion(address target) private view returns (uint8) {
        return uint8(uint256(vm.load(target, bytes32(0))));
    }
}
