import SwiftUI
import UIKit
import AVKit

class HapticManager {
    static let shared = HapticManager()

    #if os(iOS)
    private let selectionGenerator = UISelectionFeedbackGenerator()
    private let impactGenerator = UIImpactFeedbackGenerator(style: .medium)
    private let lightImpactGenerator = UIImpactFeedbackGenerator(style: .light)
    private let rigidImpactGenerator = UIImpactFeedbackGenerator(style: .rigid)
    private let notificationGenerator = UINotificationFeedbackGenerator()
    #endif

    private init() {
        #if os(iOS)
        selectionGenerator.prepare()
        impactGenerator.prepare()
        lightImpactGenerator.prepare()
        rigidImpactGenerator.prepare()
        notificationGenerator.prepare()
        #endif
    }

    func start() {}
    func stop() {}

    func impact() {
        #if os(iOS)
        impactGenerator.impactOccurred()
        #endif
    }

    func success() {
        #if os(iOS)
        notificationGenerator.notificationOccurred(.success)
        #endif
    }

    func playScrollTick() {
        #if os(iOS)
        lightImpactGenerator.impactOccurred()
        #endif
    }

    func playDragStart() {
        #if os(iOS)
        rigidImpactGenerator.impactOccurred()
        #endif
    }
}
