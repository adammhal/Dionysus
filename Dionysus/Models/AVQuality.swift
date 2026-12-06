import SwiftUI
import UIKit
import AVKit

enum AVQuality: String, CaseIterable, Identifiable {
    case normal = "Normal"
    case dolbyVision = "Dolby Vision"
    case dolbyAtmos = "Dolby Atmos"

    var id: String { self.rawValue }

    var queryTerm: String? {
        switch self {
        case .normal: return nil
        case .dolbyVision: return "vision"
        case .dolbyAtmos: return "atmos"
        }
    }
}
