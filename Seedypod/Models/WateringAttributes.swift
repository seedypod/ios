import ActivityKit
import Foundation

struct WateringAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let expectedEnd: Date
    }

    let run: String
}
