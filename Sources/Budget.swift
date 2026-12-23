import Foundation

/// Planning only: a preference is not an iOS memory allocation.
struct BudgetPlan {
    let headroomMiB: Int
    let requestedGameMiB: Int
    let jitCacheMiB: Int
    let reserveMiB: Int
    var suggestedGameMiB: Int {
        max(0, min(requestedGameMiB, headroomMiB - jitCacheMiB - reserveMiB))
    }
    var fits: Bool { suggestedGameMiB >= requestedGameMiB }
}
