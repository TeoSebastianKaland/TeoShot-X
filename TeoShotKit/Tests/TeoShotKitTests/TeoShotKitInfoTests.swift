import Testing
@testable import TeoShotKit

@Test func versionIsThreeComponentSemver() {
    let components = TeoShotKitInfo.version.split(separator: ".")
    #expect(components.count == 3)
    #expect(components.allSatisfy { UInt($0) != nil })
}
