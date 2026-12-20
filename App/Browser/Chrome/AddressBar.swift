import UIKit

/// The summonable address/search field. One instance for both displays: folding or
/// unfolding only moves it (different constraints), so typed text, selection and the
/// keyboard all survive the transition.
final class AddressBar: UIView, UITextFieldDelegate {
    var onSubmit: ((String) -> Void)?
    var onCancel: (() -> Void)?

    let field = UITextField()
    let glass = GlassView(cornerRadius: 24, interactive: false)
    private let icon = UIImageView(image: UIImage(systemName: "magnifyingglass"))

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)

        icon.tintColor = .secondaryLabel
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.setContentHuggingPriority(.required, for: .horizontal)

        field.translatesAutoresizingMaskIntoConstraints = false
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.placeholder = "Search or enter address"
        field.keyboardType = .webSearch
        field.returnKeyType = .go
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.textContentType = .URL
        field.clearButtonMode = .whileEditing
        field.enablesReturnKeyAutomatically = true
        field.delegate = self

        glass.contentView.addSubview(icon)
        glass.contentView.addSubview(field)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 48),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            icon.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor, constant: 16),
            icon.centerYAnchor.constraint(equalTo: glass.contentView.centerYAnchor),
            field.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            field.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor, constant: -10),
            field.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
            field.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func begin(with url: URL?) {
        // Keep a half-typed address if the field is summoned again before submitting.
        if field.text?.isEmpty ?? true { field.text = url?.absoluteString }
        field.becomeFirstResponder()
        DispatchQueue.main.async { self.field.selectAll(nil) }
    }

    func reset() {
        field.text = nil
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        onSubmit?(textField.text ?? "")
        return false
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.contains(where: { $0.key?.keyCode == .keyboardEscape }) {
            onCancel?()
            return
        }
        super.pressesBegan(presses, with: event)
    }
}
