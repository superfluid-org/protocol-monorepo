// SPDX-License-Identifier: AGPLv3
pragma solidity ^0.8.23;

import { Initializable } from "./Initializable.sol";

abstract contract BeaconProxiable is Initializable {
    constructor() {
        _disableInitializers();
    }

    /**
     * @dev Proxiable UUID marker function, this would help to avoid wrong logic
     *      contract to be used for upgrading.
     */
    function proxiableUUID() public pure virtual returns (bytes32);
}