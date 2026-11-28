import Foundation

@main
struct SKEDRegionalEntityRegression {
    static func main() {
        let counts = ["North America": 51, "South America": 32, "Europe": 67,
                      "Asia": 54, "Africa": 76, "Oceania": 60]
        precondition(SKEDEntityCatalog.entities.count == 340)
        precondition(Set(SKEDEntityCatalog.entities.map(\.code)).count == 337)
        precondition(Set(SKEDEntityCatalog.entities.map(\.id)).count == 340)
        for (region, count) in counts {
            let entities = SKEDEntityCatalog.entities(in: region)
            precondition(entities.count == count)
            for entity in entities {
                precondition(SKEDEntityCatalog.entity(for: entity.id)?.code == entity.code)
                if entity.code == 0 {
                    precondition(entity.name == "Northern Cyprus")
                    precondition(DXCCEntityCatalog.entity(named: entity.name) == nil)
                } else {
                    precondition(DXCCEntityCatalog.byCode[entity.code] != nil)
                    precondition(DXCCEntityCatalog.entity(named: entity.name)?.code == entity.code)
                }
            }
        }
        for name in ["Easter Island", "Fernando de Noronha", "Galapagos Islands",
                     "Juan Fernandez Islands", "Malpelo Island", "San Felix",
                     "St Peter & St Paul Rocks", "Trindade and Martim Vaz Island"] {
            let entity = SKEDEntityCatalog.entities.first { $0.name == name }!
            precondition(SKEDEntityCatalog.directoryISO(for: entity, in: nil) == nil,
                         "A distinct island must not use parent-country rankings")
        }
        precondition(SKEDEntityCatalog.regionName(for: "na") == "North America")
        precondition(SKEDEntityCatalog.regionName(for: "sam") == "South America")
        precondition(SKEDEntityCatalog.regionName(for: "me") == "Asia")
        print("SKED regional entity regression passed: 340 supplied rows, 337 DXCC codes and one separately identified entity")
    }
}
