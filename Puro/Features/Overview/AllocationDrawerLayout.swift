import SwiftUI

enum AllocationDrawerLayout {
    static func handleHeight(labelHeight: CGFloat) -> CGFloat {
        80 + max(0, labelHeight - 20)
    }

    static func canPresent(atRoot: Bool, locked: Bool, hasOtherSheet: Bool) -> Bool {
        atRoot && !locked && !hasOtherSheet
    }
}
