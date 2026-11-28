import Foundation

/// Active DXCC entities that are islands, island groups, or island-based
/// entities. The classification is explicit by ADIF code so aliases and
/// display-name changes cannot silently move an entity in or out of this view.
nonisolated enum DXCCIslandCatalog {
    static let codes: Set<Int> = [
        // North America and the Caribbean
        12, 17, 36, 43, 60, 62, 64, 65, 69, 70, 72, 77, 78, 79, 82, 84,
        89, 94, 95, 96, 97, 98, 123, 182, 202, 211, 213, 216, 237, 249, 252, 277, 285, 516,
        518, 519,
        // South America and the South Atlantic
        47, 71, 90, 91, 124, 125, 141, 161, 217, 235, 238, 240, 241, 253, 273, 517, 520,
        // Europe and the North Atlantic
        5, 21, 29, 40, 45, 61, 106, 114, 118, 122, 149, 167, 214, 222,
        225, 242, 245, 256, 257, 259,
        // Africa and the Indian/South Atlantic oceans
        4, 10, 24, 33, 35, 38, 41, 99, 111, 131, 153, 165, 169, 195, 205, 207,
        219, 250, 274, 276, 379, 409, 411, 438, 453,
        // Asia
        11, 142, 159, 192, 215, 304, 315, 321, 327, 339, 375, 381, 386,
        // Oceania and the Pacific
        9, 16, 20, 22, 31, 34, 46, 48, 103, 110, 133, 138, 147, 157, 158, 160,
        162, 166, 168, 170, 171, 172, 173, 174, 175, 176, 177, 185, 188, 189, 190, 191,
        197, 199, 247, 270, 282, 297, 298, 301, 303, 345, 490,
        460, 489, 505, 506, 507, 508, 509, 511, 512, 513, 515
    ]
}
