import SwiftUI
import UIKit

/// A picture kept on the Mac, loaded when it is shown; a tap opens it full screen.
struct RemotePicture: View {
    let path: String
    var label = "Immagine"
    var maxHeight: CGFloat = 240
    @Environment(\.macSession) private var session
    @Environment(\.projectID) private var project
    @State private var image: UIImage?
    @State private var failed = false
    @State private var showsFull = false

    init(path: String, label: String = "Immagine", maxHeight: CGFloat = 240) {
        self.path = path
        self.label = label
        self.maxHeight = maxHeight
    }

    /// Decoded pictures stay while the app lives: a conversation scrolled back shows them at once.
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 60
        return cache
    }()

    var body: some View {
        Group {
            if let image {
                Button { showsFull = true } label: {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: maxHeight)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(label)
                .accessibilityHint("Apre l'immagine a schermo intero")
            } else if failed {
                Label("Immagine non disponibile", systemImage: "photo")
                    .foregroundStyle(.secondary)
            } else {
                ProgressView().frame(width: 120, height: 120)
            }
        }
        .task(id: path) { await load() }
        .fullScreenCover(isPresented: $showsFull) {
            if let image { PictureViewer(image: image, label: label) }
        }
    }

    private func load() async {
        guard let session else { failed = true; return }
        let key = "\(session.id)|\(path)" as NSString
        if let cached = Self.cache.object(forKey: key) {
            image = cached
            return
        }
        image = nil
        failed = false
        guard let data = await session.picture(path, project: project),
              let decoded = await UIImage(data: data)?.byPreparingForDisplay() else {
            failed = true
            return
        }
        Self.cache.setObject(decoded, forKey: key)
        image = decoded
    }
}

/// A picture at full screen: pinch, pan and double tap to zoom.
struct PictureViewer: View {
    let image: UIImage
    let label: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ZoomableImage(image: image, label: label).ignoresSafeArea()
            VStack {
                HStack {
                    ShareLink(item: Image(uiImage: image), preview: SharePreview(label, image: Image(uiImage: image))) {
                        Image(systemName: "square.and.arrow.up")
                            .frame(width: 44, height: 44)
                            .background(.black.opacity(0.5), in: Circle())
                    }
                    .accessibilityLabel("Condividi")
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .frame(width: 44, height: 44)
                            .background(.black.opacity(0.5), in: Circle())
                    }
                    .accessibilityLabel("Chiudi")
                }
                .font(.headline)
                .foregroundStyle(.white)
                .padding()
                Spacer()
            }
        }
        .preferredColorScheme(.dark)
    }
}

/// A picture written in an answer. Pictures on the internet load only after consent: their address can carry data out.
struct LinkedImage: View {
    let url: URL
    let alt: String
    @State private var asksConsent = false
    @State private var isAllowed = false

    init(url: URL, alt: String) {
        self.url = url
        self.alt = alt
    }

    private var isRemote: Bool { url.scheme == "http" || url.scheme == "https" }
    private var host: String { url.host() ?? url.absoluteString }

    var body: some View {
        if isRemote {
            if isAllowed {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFit().frame(maxHeight: 240).accessibilityLabel(alt)
                    case .failure:
                        Label("Immagine non disponibile: \(host)", systemImage: "photo").foregroundStyle(.secondary)
                    default:
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Button { asksConsent = true } label: {
                    Label("Carica l'immagine da \(host)", systemImage: "photo")
                }
                .buttonStyle(.bordered)
                .confirmationDialog("Caricare l'immagine da internet?", isPresented: $asksConsent, titleVisibility: .visible) {
                    Button("Carica") { isAllowed = true }
                    Button("Annulla", role: .cancel) {}
                } message: {
                    Text(url.absoluteString)
                }
            }
        } else if url.scheme == nil || url.scheme == "file" {
            RemotePicture(path: url.path(percentEncoded: false), label: alt)
        } else {
            Text(alt).foregroundStyle(.secondary)
        }
    }
}

/// Hosts the zooming scroll view of `PictureViewer`.
private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage
    let label: String

    func makeUIView(context: Context) -> ZoomScrollView { ZoomScrollView(image: image, label: label) }

    func updateUIView(_ view: ZoomScrollView, context: Context) {}
}

/// Fits the picture to the screen, centres it while it is smaller than the view and zooms from 1 to 6 times.
private final class ZoomScrollView: UIScrollView, UIScrollViewDelegate {
    private let imageView: UIImageView

    init(image: UIImage, label: String) {
        imageView = UIImageView(image: image)
        super.init(frame: .zero)
        imageView.isAccessibilityElement = true
        imageView.accessibilityLabel = label
        addSubview(imageView)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 6
        backgroundColor = .clear
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Non usato") }

    override func layoutSubviews() {
        super.layoutSubviews()
        if zoomScale == minimumZoomScale { fit() }
        centerContent()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerContent() }

    private func fit() {
        guard let size = imageView.image?.size, size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 else { return }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        imageView.frame = CGRect(origin: .zero, size: fitted)
        contentSize = fitted
    }

    private func centerContent() {
        let insets = UIEdgeInsets(
            top: max(0, (bounds.height - contentSize.height) / 2),
            left: max(0, (bounds.width - contentSize.width) / 2),
            bottom: max(0, (bounds.height - contentSize.height) / 2),
            right: max(0, (bounds.width - contentSize.width) / 2))
        if contentInset != insets { contentInset = insets }
    }

    @objc private func doubleTapped(_ tap: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale {
            setZoomScale(minimumZoomScale, animated: true)
            return
        }
        let point = tap.location(in: imageView)
        let size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
        zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
    }
}
