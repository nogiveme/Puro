import XCTest
@testable import Puro

final class AllocationDrawerLayoutTests: XCTestCase {
    func testSheetOnlyAppearsOnUnlockedHomeWithoutAnotherPresentation() {
        XCTAssertTrue(AllocationDrawerLayout.canPresent(atRoot: true, locked: false, hasOtherSheet: false))
        XCTAssertFalse(AllocationDrawerLayout.canPresent(atRoot: false, locked: false, hasOtherSheet: false))
        XCTAssertFalse(AllocationDrawerLayout.canPresent(atRoot: true, locked: true, hasOtherSheet: false))
        XCTAssertFalse(AllocationDrawerLayout.canPresent(atRoot: true, locked: false, hasOtherSheet: true))
    }
}
