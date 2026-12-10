import SwiftUI

/// The macOS 27 SDK turns `@State` into a macro whose plugin ships only with Xcode.
/// This alias reaches the underlying property wrapper, so the app builds with Command Line Tools.
typealias ViewState<Value> = SwiftUI.State<Value>
