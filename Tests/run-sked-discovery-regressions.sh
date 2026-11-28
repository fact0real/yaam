#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
regression_dir="$(mktemp -d /tmp/yaam-sked-regressions.XXXXXX)"
trap 'rm -rf "$regression_dir"' EXIT
sources=(YAAM/SKEDCountryDiscovery.swift YAAM/SKEDContactDiscovery.swift YAAM/SKEDDirectoryService.swift YAAM/SKEDGeographyService.swift YAAM/SKEDEntityCatalog.swift YAAM/QRZRankAPIContract.swift YAAM/CSVExportSafety.swift YAAM/SKEDPlanning.swift YAAM/DXCCEntityCatalog.swift YAAM/DXCCDatabase.swift YAAM/CountryFlagEngine.swift YAAM/CountryNameNormalizer.swift)
for suite in SKEDReadinessRegression SKEDCountryDiscoveryRegression SKEDContactDiscoveryRegression SKEDDirectoryContractRegression SKEDGeographyContractRegression SKEDPlanningRegression SKEDRegionalEntityRegression; do
    swiftc -parse-as-library "Tests/$suite.swift" "${sources[@]}" -o "$regression_dir/$suite"
    "$regression_dir/$suite"
done
