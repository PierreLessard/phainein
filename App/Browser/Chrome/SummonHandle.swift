import UIKit

/// The one control on the outer display: a 44-pt glass handle in the thumb corner.
///
/// - tap: address field
/// - long press: the menu (UIButton's native context menu, with its own haptics)
/// - swipe sideways: previous / next tab
/// - swipe up: tab switcher (reserved; next iteration)
final class SummonHandle: UIView {
    var onTap: (() -> Void)?
    var onSwipe: ((Int) -> Void)?
    var onSwipeUp: (() -> Void)?

    let button = UIButton(type: .system)
    let glass = GlassView(cornerRadius: 22)
    private var panStart: CGPoint = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)

        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: "line.3.horizontal", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        config.baseForegroundColor = .label
        button.configuration = config
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityLabel = "Address and menu"
        button.accessibilityHint = "Tap for the address field. Touch and hold for the menu."
        button.showsMenuAsPrimaryAction = false
        button.addAction(UIAction { [weak self] _ in self?.onTap?() }, for: .primaryActionTriggered)
        glass.contentView.addSubview(button)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 44),
            heightAnchor.constraint(equalToConstant: 44),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            button.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor),
            button.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
            button.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),
        ])

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.cancelsTouchesInView = true
        addGestureRecognizer(pan)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Hit area bigger than the glass: thumbs are imprecise.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -10, dy: -10).contains(point)
    }

    @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
        let t = pan.translation(in: self)
        switch pan.state {
        case .changed:
            // Follow the finger a little, rubber-banded, so the gesture feels physical.
            transform = CGAffineTransform(translationX: t.x * 0.25, y: min(0, t.y) * 0.25)
        case .ended, .cancelled:
            let v = pan.velocity(in: self)
            UIView.animate(withDuration: 0.35, delay: 0, usingSpringWithDamping: 0.7, initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.transform = .identity
            }
            guard pan.state == .ended else { return }
            if abs(t.x) > 40 || abs(v.x) > 500, abs(t.x) > abs(t.y) {
                onSwipe?(t.x < 0 ? 1 : -1)  // swipe left → next tab, like paging
            } else if t.y < -40 || v.y < -500 {
                onSwipeUp?()
            }
        default:
            break
        }
    }
}
