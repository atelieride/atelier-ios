import AtelierCore
import Observation
import PhotosUI
import SwiftUI

/// The images the composer holds for the next prompt, kept by the session's screen beside its draft so they outlive
/// a visit to the live terminal. Each shows as a thumbnail from the moment it comes (a paste, the Photos picker) and
/// can go once it is made ready (`ImagePreparation`, off the main thread). At most five, as a message carries.
@MainActor
@Observable
final class ComposerImages {
    struct Item: Identifiable, Equatable {
        let id: UUID
        /// Nil while it is being made ready.
        var image: OutgoingImage?
    }

    private(set) var items: [Item] = []
    /// Why an image didn't come in (one too many, one that can't be read), until the next change.
    private(set) var problem: String?

    /// Loads one image's bytes, nil when it has none.
    typealias Load = @MainActor @Sendable () async -> Data?

    static let limit = ImagePreparation.perMessage
    static let tooMany = "Up to \(limit) images in a message."

    var remaining: Int { max(0, Self.limit - items.count) }
    var isEmpty: Bool { items.isEmpty }
    /// Some image is still being made ready: Send waits for it.
    var preparing: Bool { items.contains { $0.image == nil } }
    var ids: [UUID] { items.map(\.id) }

    /// What a paste hands over: its images, as many as there is room for.
    func add(_ providers: [NSItemProvider]) {
        add(ImageIntake.images(in: providers).map { provider -> Load in
            // Item providers load from any thread.
            nonisolated(unsafe) let provider = provider
            return { await ImageIntake.data(provider) }
        })
    }

    /// Images to load, as many as there is room for; the rest are left out, saying so.
    func add(_ loaders: [Load]) {
        problem = loaders.count > remaining ? Self.tooMany : nil
        for load in loaders.prefix(remaining) {
            let id = UUID()
            items.append(Item(id: id, image: nil))
            Task { [weak self] in
                do {
                    guard let data = await load() else { throw ImagePreparation.Failure.unreadable }
                    let image = try await ImageIntake.prepare(data)
                    self?.prepared(id, image)
                } catch {
                    self?.failed(id, ImageUpload.problem(error))
                }
            }
        }
    }

    /// The Photos picker's choice.
    func add(_ picked: [PhotosPickerItem]) {
        add(picked.map { item -> Load in { try? await item.loadTransferable(type: Data.self) } })
    }

    func remove(_ id: UUID) {
        problem = nil
        items.removeAll { $0.id == id }
    }

    /// Everything ready, handed to a send: the composer holds none any more.
    func take() -> [OutgoingImage] {
        let images = items.compactMap(\.image)
        items = []
        problem = nil
        return images
    }

    /// Images a send gave back come first again, before any added meanwhile; past five, the last ones go, saying so.
    func giveBack(_ images: [OutgoingImage]) {
        guard !images.isEmpty else { return }
        let all = images.map { Item(id: $0.id, image: $0) } + items
        if all.count > Self.limit { problem = Self.tooMany }
        items = Array(all.prefix(Self.limit))
    }

    private func prepared(_ id: UUID, _ image: OutgoingImage) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].image = image
    }

    private func failed(_ id: UUID, _ message: String) {
        guard items.contains(where: { $0.id == id }) else { return }
        items.removeAll { $0.id == id }
        problem = message
    }
}

/// The composer's images above its field, each with × to take it out; the one being made ready shows a spinner.
struct ComposerThumbnails: View {
    let images: ComposerImages
    @Environment(\.motionReduced) private var reduced
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 56
    /// How far a ×'s 44 pt reach past a tile's corner: 7 pt of offset and 12 of the cross's own margin.
    static let reach: CGFloat = 19

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(Array(images.items.enumerated()), id: \.element.id) { index, item in
                    tile(item, number: index + 1)
                        .transition(reduced ? .opacity : .scale(scale: 0.85).combined(with: .opacity))
                }
            }
            // Room for each ×'s whole 44 pt over its corner: the strip takes no touch past its edges.
            .padding(.top, Self.reach)
            .padding(.trailing, Self.reach)
            .padding(.leading, 2)
        }
        .scrollBounceBehavior(.basedOnSize)
        // Laid out where the thumbnails sit: the room for the × reaches over the space above and beside.
        .padding(.top, 7 - Self.reach)
        .padding(.trailing, 7 - Self.reach)
        .animation(reduced ? Motion.standard(120) : Motion.soft(240), value: images.ids)
    }

    private func tile(_ item: ComposerImages.Item, number: Int) -> some View {
        ThumbnailTile(image: item.image, side: side)
            .overlay {
                if item.image == nil { BrandSpinner(size: 16, lineWidth: 2) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Image \(number)")
            .accessibilityValue(item.image == nil ? "Getting it ready" : "")
            .accessibilityIdentifier("composer-image-\(number)")
            .overlay(alignment: .topTrailing) {
                RemoveImageButton(number: number) { images.remove(item.id) }
                    .offset(x: 7, y: -7)
            }
    }
}

/// A thumbnail's ×: a small round key over its corner, a finger's worth to tap.
private struct RemoveImageButton: View {
    let number: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Aurora.text)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Aurora.bg3))
                .overlay(Circle().strokeBorder(Aurora.lineStrong, lineWidth: 1))
                // 44 pt to tap, more than the cross shows.
                .contentShape(Circle().inset(by: -12))
        }
        .buttonStyle(RemoveImageStyle())
        .accessibilityLabel("Image \(number), remove")
        .accessibilityIdentifier("composer-image-\(number)-remove")
    }
}

/// Pressed, it darkens; nothing shrinks or shifts.
private struct RemoveImageStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.1 : 0)
            .animation(Aurora.fast, value: configuration.isPressed)
    }
}
