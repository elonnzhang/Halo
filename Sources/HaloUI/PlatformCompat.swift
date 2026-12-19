import SwiftUI

// MARK: - macOS 13 compatibility shims
//
// Halo targets macOS 13+. A handful of SwiftUI APIs we'd otherwise use were
// added in 14. These shims keep the call sites readable while routing
// older platforms to the closest equivalent.

public extension View {
    /// `onChange(of:)` trailing closure on macOS 14+, single-arg
    /// `onChange(of:perform:)` on older.
    @ViewBuilder
    func compatOnChange<V: Equatable>(
        of value: V,
        perform: @escaping (V) -> Void
    ) -> some View {
        if #available(macOS 14.0, *) {
            self.onChange(of: value) { _, new in perform(new) }
        } else {
            self.onChange(of: value, perform: perform)
        }
    }
}
