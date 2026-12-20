import UIKit

/// The inner display's slim vertical strip: back, forward, address, tabs, menu.
/// Lives on the leading or trailing edge (config `layout.inner.stripEdge`) and slides
/// off that edge while you scroll down. A hairline sliver stays so you can call it back.
final class ControlStrip: UIView {
    let back = ControlStrip.button("chevron.backward", "Back")
    let forward = ControlStrip.button("chevron.forward", "Forward")
    let address = ControlStrip.button("magnifyingglass", "Address")
    let tabs = ControlStrip.button("square.on.square", "Tabs")
    let more = ControlStrip.button("ellipsis", "Menu")
    let glass = GlassView(cornerRadius: 22)

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)
        let stack = UIStackView(arrangedSubviews: [back, forward, address, tabs, more])
        stack.axis = .vertical
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        glass.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 44),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: glass.contentView.topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor, constant: -6),
        ])
        tabs.showsMenuAsPrimaryAction = true
        more.showsMenuAsPrimaryAction = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func button(_ symbol: String, _ label: String) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium))
        config.baseForegroundColor = .label
        let b = UIButton(configuration: config)
        b.accessibilityLabel = label
        b.heightAnchor.constraint(equalToConstant: 44).isActive = true
        return b
    }

    func update(canGoBack: Bool, canGoForward: Bool, tabCount: Int) {
        back.isEnabled = canGoBack
        forward.isEnabled = canGoForward
        let symbol = tabCount <= 50 ? "\(tabCount).square" : "square.on.square"
        tabs.configuration?.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium))
        tabs.accessibilityValue = "\(tabCount) tabs"
    }
}
