import UIKit

/// Root view that keeps floating chrome out of the fold.
///
/// Apple's contract (UIView.ReservedRegion docs): read `reservedRegions(kind:options:)`
/// inside `updateConstraints()` and UIKit re-runs it whenever regions change, e.g. when
/// the phone goes from flat to partially folded. The page itself is continuous content,
/// so it is allowed to cross the fold; only the address field moves.
final class BrowserRootView: UIView {
    /// Called during updateConstraints with the active vertical fold (book pose), if any,
    /// in this view's coordinates.
    var onFoldChange: ((CGRect?) -> Void)?

    override func updateConstraints() {
        var fold: CGRect?
        if #available(iOS 27.1, *) {
            // A tall division is a vertical fold: content sits side by side.
            fold = reservedRegions(kind: .division)
                .first { $0.isActive && $0.frame.height > $0.frame.width }?
                .frame
        }
        onFoldChange?(fold)
        super.updateConstraints()
    }
}
