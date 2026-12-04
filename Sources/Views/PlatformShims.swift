import SwiftUI

/// Small cross-platform helpers so shared views avoid UIKit-only modifiers.
extension View {
    /// Disable automatic capitalization where the platform supports it.
    @ViewBuilder func hiveNoAutocapitalization() -> some View {
        #if os(iOS)
        self.textInputAutocapitalization(.never)
        #else
        self
        #endif
    }

    /// Capitalize every character (pairing codes) where the platform supports it.
    @ViewBuilder func hiveCharacterAutocapitalization() -> some View {
        #if os(iOS)
        self.textInputAutocapitalization(.characters)
        #else
        self
        #endif
    }

    /// TV composition needs room for text and readable recipient tiles.
    @ViewBuilder func hiveComposerPresentation<Content: View>(isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Content) -> some View {
        #if os(tvOS)
        self.fullScreenCover(isPresented: isPresented, content: content)
        #else
        self.sheet(isPresented: isPresented, content: content)
        #endif
    }

    /// Present the recipient and the composer together, including on the first tap.
    @ViewBuilder func hiveComposerPresentation<Item: Identifiable, Content: View>(item: Binding<Item?>,
        @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        #if os(tvOS)
        self.fullScreenCover(item: item, content: content)
        #else
        self.sheet(item: item, content: content)
        #endif
    }

    /// tvOS full-screen covers have a transparent default surface.
    @ViewBuilder func hiveComposerBackground() -> some View {
        #if os(tvOS)
        self.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(white: 0.08).ignoresSafeArea())
        #else
        self
        #endif
    }

    /// Mac sheets have no intrinsic size; give them a usable minimum.
    @ViewBuilder func hiveSheetFrame() -> some View {
        #if os(macOS)
        self.frame(minWidth: 480, minHeight: 420)
        #else
        self
        #endif
    }
}

/// Name sent when a device starts pairing.
enum HiveDeviceName {
    @MainActor static var current: String {
        #if os(macOS)
        return ProcessInfo.processInfo.hostName
        #else
        return UIDevice.current.name
        #endif
    }
}
