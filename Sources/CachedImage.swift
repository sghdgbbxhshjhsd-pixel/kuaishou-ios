import SwiftUI

/// Thin wrapper over the ported DouDuo CachedAsyncImage (DouDuoPort/
/// CachedAsyncImage.swift, GPL-3.0): memory+disk cache, synchronous
/// first-frame hit. Kept so existing call sites keep their shape.
struct CachedImage: View {
    let url: URL?
    var contentMode: ContentMode = .fill

    var body: some View {
        CachedAsyncImage(url: url) { image in
            image.resizable().aspectRatio(contentMode: contentMode)
        } placeholder: {
            Color.white.opacity(0.06)
        }
    }
}
