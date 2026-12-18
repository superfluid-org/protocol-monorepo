const sfMetadata = require("@superfluid-finance/metadata");

module.exports = function getConfig(chainId) {

    const EXTRA_CONFIG = {
        // here go the trusted forwarders which aren't part of the framework contracts

        // Local Testing
        31337: {
            // for local testing (hardhat node default chainId)
            // this is a fake forwarder address, it is to test the deployment script
            trustedForwarders: ["0x3075b4dc7085C48A14A5A39BBa68F58B19545971"],
            // Keep IDA fully usable and SuperApp registration open in local unit tests.
            gov_enableAppWhiteListing: false,
            idaNewActivityFrozen: false,
            idaMaxNumSubscriptions: 256,
        },
        6777: {
            // for coverage testing
            // this is a fake forwarder address, it is to test the deployment script
            trustedForwarders: ["0x3075b4dc7085C48A14A5A39BBa68F58B19545971"],
            gov_enableAppWhiteListing: false,
            idaNewActivityFrozen: false,
            idaMaxNumSubscriptions: 256,
        },

        // persistent chains

        // optimism-mainnet — IDA remains enabled; cap approved slots at 32
        10: {
            idaNewActivityFrozen: false,
            idaMaxNumSubscriptions: 32,
        },
        // optimism-sepolia
        11155420: {
            idaNewActivityFrozen: false,
            idaMaxNumSubscriptions: 32,
        },

        // eth-mainnet
        1: {
            // we keep it low because mainnet is expensive and we don't want solvency risks
            appCallbackGasLimit: 3000000,
        },

        // xdai-mainnet
        100: {
            // half of the block gas limit of 17M
            appCallbackGasLimit: 8500000,
        },

        // avalanche-fuji
        43113: {
            // half of the block gas limit of 15M
            appCallbackGasLimit: 7500000,
        },
        // avalanche-c
        43114: {
            // half of the block gas limit of 15M
            appCallbackGasLimit: 7500000,
        },

        // Celo Mainnet
        42220: {
            // permissionless nomore
            //gov_enableAppWhiteListing: false,
        },

        // arc-mainnet rejects the canonical ERC-1820 transaction without replay protection.
        5042: {
            withoutERC1820: true,
        },

        // scroll-mainnet
        534352: {
            // we keep it low in order to minimize the chance of "proof overflows"
            // see https://docs.scroll.io/en/technology/sequencer/execution-node/#circuit-capacity-checker
            appCallbackGasLimit: 3000000,
        },
    };

    const sfNw = sfMetadata.getNetworkByChainId(chainId);
    // if no entry exists in metadata, it's probably a devnet and gets the same default params as testnets
    return {
        isTestnet: process.env.IS_TESTNET || !sfNw || sfNw.isTestnet ? true : false,
        // default liquidation period is 4h for mainnets, 1h for testnets
        liquidationPeriod: 3600 * (!sfNw || sfNw.isTestnet ? 1 : 4),
        // default patrician period is 20% of theliquidation period
        patricianPeriod: 3600 * (!sfNw || sfNw.isTestnet ? 1 : 4) * 0.2,
        // Enable SuperApp whitelisting by default (fail-closed for unlisted mainnets);
        // known testnets, IS_TESTNET, and local test chains (31337/6777) override to false.
        gov_enableAppWhiteListing: process.env.IS_TESTNET || sfNw?.isTestnet ? false : true,
        // mainnets don't use the TestGovernance contract
        disableTestGovernance: process.env.DISABLE_TEST_GOVERNANCE || !sfNw || sfNw.isTestnet ? false : true,
        // default token list for the test deployments (empty for mainnets)
        tokenList: !sfNw || sfNw.isTestnet ? ["fDAIx", "fUSDCx", "fTUSDx"] : [],
        data: {
            initialBlockNumber: sfNw?.startBlockV1 || 0,
            getLogsRange: sfNw?.logsQueryRange || 5000,
        },
        cfaFwd: sfNw?.contractsV1?.cfaV1Forwarder || "0xcfA132E353cB4E398080B9700609bb008eceB125",
        gdaFwd: sfNw?.contractsV1?.gdaV1Forwarder || "0x6dA170169d5Fca20F902b7E5755346a97c94B07c",
        macroFwd: sfNw?.contractsV1?.macroForwarder || "0xFD0268E33111565dE546af2675351A4b1587F89F",
        nativeTokenSymbol: sfNw?.nativeTokenSymbol || "ETH",
        metadata: sfNw,
        resolverAddress: global?.process.env.RESOLVER_ADDRESS || sfNw?.contractsV1?.resolver,
        trustedForwarders: sfNw?.trustedForwarders,
        // 12M (was 15M) so terminate+jail fits under EIP-7825's 2^24 (~16.78M) tx gas cap
        appCallbackGasLimit: 12000000,
        // Freeze IDA new activity by default. Optimism (+ op sepolia) override in EXTRA_CONFIG.
        // Frozen networks cannot allocate approved slots; preserve the historical cap.
        idaNewActivityFrozen: true,
        idaMaxNumSubscriptions: 256,
        ...EXTRA_CONFIG[chainId]
    };
};
