#if os(iOS)
import PostHog
import SwiftUI

extension View {
    /// Keeps a view out of session replay: account names and live boards never leave the phone.
    public func keptFromReplay() -> some View { postHogMask() }
}
#endif
