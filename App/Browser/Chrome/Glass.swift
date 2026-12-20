import UIKit

/// A Liquid Glass surface (iOS 26+ `UIGlassEffect`). Private tabs tint it indigo.
final class GlassView: UIVisualEffectView {
    private let glass: UIGlassEffect

    init(cornerRadius: CGFloat, interactive: Bool = true) {
        glass = UIGlassEffect(style: .regular)
        glass.isInteractive = interactive
        super.init(effect: glass)
        layer.cornerRadius = cornerRadius
        layer.cornerCurve = .continuous
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var isPrivate = false {
        didSet {
            guard isPrivate != oldValue else { return }
            glass.tintColor = isPrivate ? UIColor.systemIndigo.withAlphaComponent(0.45) : nil
            effect = glass
        }
    }
}

enum Haptics {
    @MainActor static var enabled = true

    @MainActor static func tap() {
        guard enabled else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    @MainActor static func step() {
        guard enabled else { return }
        UISelectionFeedbackGenerator().selectionChanged()
    }
}
