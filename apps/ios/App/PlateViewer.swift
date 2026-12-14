import SwiftUI

/// Full-size view of the plate — the extension's <dialog> viewer, on iOS.
/// Pinch to zoom, double-tap to toggle, tap the mark (or VoiceOver escape)
/// to close. A failed load offers a retry instead of spinning forever.
struct PlateViewer: View {
    let article: Article
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @State private var phase: Phase = .loading
    @State private var attempt = 0

    private enum Phase {
        case loading, failed
        case loaded(UIImage)
    }

    private var palette: Palette { Palette.forScheme(scheme) }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            palette.paper.ignoresSafeArea()

            switch phase {
            case .loaded(let image):
                ZoomableImage(image: image, label: String(localized: "Image for \(article.title)"))
                    .ignoresSafeArea()
            case .loading:
                ProgressView().tint(palette.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel("Loading image")
            case .failed:
                VStack(spacing: 14) {
                    Text("The image couldn't be loaded.")
                        .font(.serif(17))
                        .foregroundStyle(palette.muted)
                    Button("TRY AGAIN") { attempt += 1 }
                        .font(.mono(12, weight: .medium))
                        .foregroundStyle(palette.accent)
                        .frame(minHeight: 44)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            VStack(alignment: .trailing, spacing: 0) {
                Button { dismiss() } label: {
                    Text("×")
                        .font(.serif(30))
                        .foregroundStyle(palette.muted)
                        .frame(minWidth: 44, minHeight: 44)
                        .padding(8)
                }
                .accessibilityLabel("Close")
                Spacer()
                if let page = MediaCredit.filePage(for: article.imageURL) {
                    Link("Image credits & license ↗", destination: page)
                        .font(.footnote)
                        .foregroundStyle(palette.accent)
                        .padding(12)
                        .background(palette.paper)
                }
                Text(article.description.isEmpty ? article.title : article.description)
                    .font(.mono(10))
                    .tracking(1.2)
                    .textCase(.uppercase)
                    .foregroundStyle(palette.muted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(palette.paper.opacity(0.9))
                    .accessibilityHidden(true)
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .accessibilityAction(.escape) { dismiss() }
        .task(id: attempt) { await load() }
    }

    private func load() async {
        guard let url = article.imageURL else { phase = .failed; return }
        if let cached = PlateImages.cached(url) { phase = .loaded(cached); return }
        phase = .loading
        do {
            let image = try await PlateImages.load(url)
            guard !Task.isCancelled else { return }
            phase = .loaded(image)
        } catch {
            // Dismissing mid-load cancels the task — that's not a failure.
            guard !Task.isCancelled, !LoadFailure.isCancellation(error) else { return }
            phase = .failed
        }
    }
}

/// UIScrollView-backed pinch/double-tap zoom — the native gesture set.
private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage
    let label: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 4
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.delegate = context.coordinator
        scrollView.backgroundColor = .clear

        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.frame = scrollView.bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        imageView.isAccessibilityElement = true
        imageView.accessibilityTraits = .image
        imageView.accessibilityLabel = label
        scrollView.addSubview(imageView)
        context.coordinator.imageView = imageView

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.toggleZoom(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)
        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        guard let imageView = context.coordinator.imageView else { return }
        if imageView.image !== image {
            scrollView.setZoomScale(1, animated: false)
            imageView.image = image
        }
        imageView.accessibilityLabel = label
        // While zoomed, bounds is the shrunken content-space rect — assigning
        // it would collapse the image mid-zoom. Only track size at 1x.
        if scrollView.zoomScale == 1 {
            imageView.frame = scrollView.bounds
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var imageView: UIImageView?

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        /// Zooms in on the tapped point; a second double-tap restores 1x.
        @objc func toggleZoom(_ gesture: UITapGestureRecognizer) {
            guard let scrollView = gesture.view as? UIScrollView, let imageView else { return }
            if scrollView.zoomScale > 1 {
                scrollView.setZoomScale(1, animated: true)
                return
            }
            let scale: CGFloat = 2.5
            let point = gesture.location(in: imageView)
            let size = CGSize(width: scrollView.bounds.width / scale,
                              height: scrollView.bounds.height / scale)
            let rect = CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                              width: size.width, height: size.height)
            scrollView.zoom(to: rect, animated: true)
        }
    }
}
