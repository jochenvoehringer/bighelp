import SwiftUI
import ImageIO

extension EnvironmentValues {
    @Entry var browserAnswer: String = ""
}

/// An agent's app in the chat (DESIGN.md › Agents' apps): an icon, the title, the agent's
/// description, what the app does ("Sends answers", "Live data"), and Open App. The chat only ever
/// draws this card; the page loads when the person opens it.
@MainActor
struct HTMLAppCardView: View {
    let app: HTMLAppCard
    /// The card's own ID, which keeps the answer it sent apart from other cards'.
    let cardID: String
    var activeTurn = false
    @Environment(\.browserAnswer) private var answer
    @AppStorage(LinkPreviewPreferences.enabledKey) private var showPictures = true

    @Environment(\.chatCardInteractions) private var interactions
    @Environment(\.bighelpLoaderMotionOverride) private var motion
    @Environment(\.scenePhase) private var phase
    @State private var loaded: BrowserPreview?
    @State private var loadedKey: PreviewKey?
    private var key: PreviewKey { PreviewKey(query: query, scope: identity?.scope) }
    private var preview: BrowserPreview? { loadedKey == key ? loaded : nil }
    private var query: String? {
        guard let profile = identity?.scope.profileID else { return nil }
        if legacy {
            // Local key only. Never ask the live browser to reconstruct an old reply.
            return "a_b10c02" + HTMLAppHash.sha256(Data((cardID + "\n" + answer).utf8)).prefix(26)
        }
        return BrowserPreview.queryID(for: app, profile: profile, activeTurn: activeTurn)
    }
    private var legacy: Bool {
        guard !activeTurn, let profile = identity?.scope.profileID else { return false }
        return app.isLive && !app.sendsAnswers && app.appID == BrowserPreview.liveID(for: profile)
    }
    private var watching: Bool { phase == .active && !isOpen && motion.sceneInactive != true }
    private var live: Bool { activeTurn && query != nil }
    private var browser: Bool { query != nil }
    @State private var isOpen = false
    @State private var hasAnswered = false
    @BighelpThemeReader private var theme

    /// The chat this card is in, on the computer in use. Open App waits for it.
    private var identity: ChatCardInteractionIdentity? {
        guard let interactions else { return nil }
        let identity = ChatCardInteractionIdentity(scope: interactions.scope, messageID: cardID, cardID: cardID)
        return identity.isUsable ? identity : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: BighelpTokens.space12) {
                Image(systemName: browser ? (preview?.symbol ?? "globe") : "apps.iphone")
                    .font(.bighelp(.title3, weight: .semibold))
                    .foregroundStyle(theme.actionForeground)
                    .frame(width: 44, height: 44)
                    .background(theme.action, in: .rect(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(legacy && preview != nil ? "Produkte" : app.title)
                        .font(.bighelp(.headline))
                        .foregroundStyle(theme.primaryText)
                    if preview?.rows.isEmpty != false {
                        Text(app.description)
                            .font(.bighelp(.subheadline))
                            .foregroundStyle(theme.secondaryText)
                            .lineLimit(browser ? 1 : 4)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            if let preview, browser {
                BrowserResultRows(preview: preview) { isOpen = true }
                    .preference(key: ShoppingLinksKey.self,
                                value: !live && preview.kind == "shopping" ? preview.rows.map(\.url) : [])
            }
            if browser {
                if live && preview?.frame != nil { tag("Live", symbol: nil) }
                if !live && (!legacy || preview != nil) { tag("Ergebnis", symbol: "bookmark") }
            } else if app.sendsAnswers || app.isLive {
                HStack(spacing: BighelpTokens.space8) {
                    if app.sendsAnswers { tag("Sends answers", symbol: "arrowshape.turn.up.left") }
                    if app.isLive { tag("Live data", symbol: nil) }
                }
            }
            if hasAnswered {
                Label("You sent an answer", systemImage: "checkmark")
                    .font(.bighelp(.subheadline, weight: .medium))
                    .foregroundStyle(theme.secondaryText)
            }
            Button {
                isOpen = true
            } label: {
                Text(browser ? "Browser öffnen" : "Open App")
                    .font(.bighelp(.body, weight: .semibold))
                    .foregroundStyle(theme.actionForeground)
                    .frame(maxWidth: .infinity, minHeight: max(46, BighelpTokens.hitTarget))
                    .background(theme.action, in: .rect(cornerRadius: 14, style: .continuous))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(identity == nil)
            .accessibilityIdentifier("html-app.open")
        }
        .padding(BighelpTokens.space16)
        #if targetEnvironment(macCatalyst)
        .frame(maxWidth: preview?.kind == "shopping" ? 560 : 420, alignment: .leading)
        #else
        .frame(maxWidth: 420, alignment: .leading)
        #endif
        .background(theme.surface, in: .rect(cornerRadius: BighelpCardDesignTokens.cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: BighelpCardDesignTokens.cornerRadius, style: .continuous)
                .stroke(theme.border, lineWidth: 0.5)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("html-app.card")
        .onAppear(perform: readAnswered)
        .task(id: Request(key: key, active: watching, pictures: showPictures)) {
            let requestKey = key
            if loadedKey != requestKey || live {
                loaded = nil
                loadedKey = requestKey
            }
            guard let query, let scope = identity?.scope, watching else { return }
            if !live, loaded == nil {
                let saved = await BrowserResultCache.shared.load(scope: scope, query: query)
                guard !Task.isCancelled, loadedKey == requestKey else { return }
                loaded = saved
            }
            if legacy {
                let products = BrowserPreview.products(in: answer)
                guard !products.isEmpty else { return }
                var rows = products.map(\.item)
                if let saved = loaded, saved.rows.map(\.url) == rows.map(\.url) { rows = saved.rows }
                loaded = BrowserPreview(kind: "shopping", frame: nil, items: rows, paused: nil)
                guard showPictures else { return }
                for index in rows.indices where rows[index].image == nil {
                    guard !Task.isCancelled, loadedKey == requestKey else { return }
                    let product = products[index]
                    guard let photo = await product.picture(), !Task.isCancelled, loadedKey == requestKey else { continue }
                    rows[index].image = photo
                    let result = BrowserPreview(kind: "shopping", frame: nil, items: rows, paused: nil)
                    loaded = result
                    if let data = try? JSONEncoder().encode(result) {
                        await BrowserResultCache.shared.save(String(decoding: data, as: UTF8.self), scope: scope, query: query)
                    }
                }
                return
            }
            do {
                try await Task.sleep(for: .milliseconds(250))
                repeat {
                    guard let host = HTMLAppHost.connection(), host.scope == scope.authorityID else { return }
                    let data = try? await host.api.data(agentID: scope.profileID, appID: query)
                    try Task.checkCancellation()
                    guard HTMLAppHost.connection()?.scope == host.scope else { return }
                    guard loadedKey == requestKey else { return }
                    if !live {
                        guard let json = data?.json, let result = BrowserPreview.result(json) else { return }
                        loaded = result
                        await BrowserResultCache.shared.save(json, scope: scope, query: query)
                        return
                    }
                    loaded = data?.json.flatMap(BrowserPreview.parse)
                    try await Task.sleep(for: .seconds(5))
                } while !Task.isCancelled
            } catch { return }
        }
        .bighelpFullScreenCover(isPresented: $isOpen, onDismiss: readAnswered) {
            if let interactions, let identity {
                HTMLAppScreen(app: app, agentID: interactions.scope.profileID,
                              browserScope: browser ? identity.scope.authorityID : nil, send: { message in
                    try interactions.reply(message, for: identity)
                })
            }
        }
    }

    private struct PreviewKey: Equatable {
        let query: String?
        let scope: ChatCardInteractionScope?
    }

    private struct Request: Equatable {
        let key: PreviewKey
        let active: Bool
        let pictures: Bool
    }

    private func readAnswered() {
        guard let interactions, let identity else { return }
        hasAnswered = interactions.store.reply(for: identity) != nil
    }

    private func tag(_ title: String, symbol: String?) -> some View {
        HStack(spacing: 6) {
            if let symbol {
                Image(systemName: symbol).accessibilityHidden(true)
            } else {
                Circle().fill(Color.green).frame(width: 8, height: 8).accessibilityHidden(true)
            }
            Text(title)
        }
        .font(.bighelp(.footnote, weight: .medium))
        .foregroundStyle(theme.primaryText.opacity(0.8))
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(theme.canvas, in: .capsule)
        .overlay { Capsule().stroke(theme.border, lineWidth: 0.5) }
    }
}

/// The preview namespace uses a separate read-only data ID. Scrolling past a result
/// must neither open its tab nor reset its idle timer.
struct BrowserPreview: Codable, Sendable {
    static let liveID = liveID(for: "default")
    static func liveID(for profile: String) -> String {
        "a_" + HTMLAppHash.sha256(Data("docker-browser.v1.\(profile)".utf8)).prefix(32)
    }

    static func name(for profile: String) -> String {
        profile == "default" ? "HERMES" : profile.uppercased()
    }

    static func liveCard(for profile: String) -> HTMLAppCard {
        HTMLAppCard(appID: liveID(for: profile), title: "Browser", description: name(for: profile),
                    sendsAnswers: false, isLive: true)
    }

    static func queryID(for app: HTMLAppCard, profile: String = "default", activeTurn: Bool = false) -> String? {
        guard app.isLive, !app.sendsAnswers, HTMLAppCard.isAppID(app.appID) else { return nil }
        if activeTurn { return app.appID == liveID(for: profile) ? app.appID : nil }
        guard app.appID.hasPrefix("a_b10c01") else { return nil }
        return "a_b10c02" + app.appID.dropFirst(8)
    }

    struct Product {
        let item: Item
        let photo: URL?

        @MainActor
        func picture(store: LinkPreviewStore = .shared) async -> String? {
            for target in [photo, item.destination].compactMap({ $0 }) where target.query == nil {
                guard !Task.isCancelled else { return nil }
                guard case .preview = await store.load(target),
                      let image = await store.picture(for: target), let jpeg = Self.thumbnail(image) else { continue }
                return "data:image/jpeg;base64," + jpeg.base64EncodedString()
            }
            return nil
        }

        // Treat empty lazy-loading placeholders as missing, including on white products.
        @MainActor
        static func thumbnail(_ image: UIImage) -> Data? {
            guard let cg = image.cgImage, min(cg.width, cg.height) >= 80 else { return nil }
            var pixels = [UInt8](repeating: 255, count: 32 * 32)
            let visible = pixels.withUnsafeMutableBufferPointer { buffer in
                guard let context = CGContext(data: buffer.baseAddress, width: 32, height: 32,
                    bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                context.draw(cg, in: CGRect(x: 0, y: 0, width: 32, height: 32))
                return Int(buffer.max() ?? 0) - Int(buffer.min() ?? 0) > 5
            }
            guard visible else { return nil }
            let scale = min(1, 200 / max(image.size.width, image.size.height))
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { ctx in
                UIColor.white.setFill()
                ctx.fill(CGRect(origin: .zero, size: size))
                image.draw(in: CGRect(origin: .zero, size: size))
            }
        }
    }

    // Older browser cards carry the results in the adjacent Markdown, not in the live frame.
    static func products(in answer: String) -> [Product] {
        var products: [Product] = []
        var inCode = false
        for line in answer.prefix(64_000).split(whereSeparator: \.isNewline) {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { inCode.toggle(); continue }
            guard !inCode, line.utf8.count <= 4096 else { continue }
            let links = line.matches(of: #/\[([^\]]{1,160})\]\((https://[^\s)]+)\)/#)
            guard let link = links.first, !line[..<link.range.lowerBound].hasSuffix("!"),
                  links.count == 1 || (links.count == 2 && links[1].0.hasPrefix("[Produkt]") &&
                    line[..<links[1].range.lowerBound].hasSuffix("!")) else { continue }
            let amounts = line[link.range.upperBound...].matches(of: #/[0-9][0-9.,]*\s*(?:€|EUR)/#)
            guard let amount = amounts.first else { continue }
            let item = Item(title: String(link.1), url: String(link.2), image: nil, price: String(amount.0),
                            previous: amounts.count > 1 && line[amount.range.upperBound..<amounts[1].range.lowerBound].contains("statt")
                                ? String(amounts[1].0) : nil, detail: nil, address: nil)
            guard let destination = item.destination, LinkPreviewPolicy.loadableURL(destination) == destination,
                  !products.contains(where: { $0.item.url == item.url }) else { continue }
            var photo: URL?
            if links.count == 2, let url = URL(string: String(links[1].2)), url.port == nil,
               url.query == nil, url.path.count > 1, url.absoluteString.utf8.count <= 2048,
               ["", "jpg", "jpeg", "webp", "png", "avif"].contains(url.pathExtension.lowercased()),
               LinkPreviewPolicy.loadableURL(url) == url { photo = url }
            products.append(Product(item: item, photo: photo))
            if products.count == 5 { break }
        }
        return products
    }

    struct Item: Codable, Sendable {
        let title: String
        let url: String
        var image: String?
        let price, previous, detail, address: String?

        var destination: URL? {
            guard title.count <= 160, !title.isEmpty, url.count <= 2048,
                  let link = URL(string: url), link.scheme == "https",
                  link.user == nil, link.password == nil, link.port == nil || link.port == 443,
                  let host = link.host, host.contains("."), !host.hasSuffix(".local") else { return nil }
            return link
        }

        var displayDetail: String? {
            guard let detail, !detail.isEmpty else { return nil }
            func domain(_ text: String) -> String {
                let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
            }
            return domain(detail) == domain(destination?.host ?? "") ? nil : detail
        }

        var route: URL? {
            guard let address, !address.isEmpty, address.count <= 200 else { return nil }
            var components = URLComponents(string: "https://maps.apple.com/")
            components?.queryItems = [URLQueryItem(name: "daddr", value: address)]
            return components?.url
        }
    }

    let kind, frame: String?
    let items: [Item]?
    let paused: Bool?
    var rows: [Item] { Array((items ?? []).filter { $0.destination != nil }.prefix(5)) }

    static func parse(_ json: String) -> Self? {
        guard json.utf8.count <= 1_048_576,
              let value = try? JSONDecoder().decode(Self.self, from: Data(json.utf8)),
              value.paused != true, value.frame != nil || !value.rows.isEmpty else { return nil }
        return value
    }

    static func result(_ json: String) -> Self? {
        guard let value = parse(json), value.frame == nil, !value.rows.isEmpty else { return nil }
        return Self(kind: value.kind, frame: nil, items: value.rows, paused: nil)
    }

    var symbol: String {
        switch kind {
        case "shopping": "bag"
        case "restaurant": "fork.knife"
        case "travel": "suitcase"
        case "tracking": "shippingbox"
        case "map": "map"
        default: "globe"
        }
    }
}

struct ShoppingLinksKey: PreferenceKey {
    static let defaultValue: [String] = []
    static func reduce(value: inout [String], nextValue: () -> [String]) {
        value += nextValue()
    }
}

extension MarkdownDocument {
    // Keep the original answer for copy/share and when the card hasn't loaded.
    func withoutShoppingList(_ urls: [String]) -> MarkdownDocument {
        guard !urls.isEmpty else { return self }
        return MarkdownDocument(blocks: blocks.filter { block in
            let items: [String]
            switch block {
            case .unorderedList(let list), .orderedList(_, let list): items = list
            default: return true
            }
            guard items.count == urls.count else { return true }
            return !zip(items, urls).allSatisfy { item, url in
                item.hasPrefix("[") && !item.contains("\n") &&
                    BrowserPreview.products(in: item).first?.item.url == url
            }
        })
    }
}

private struct BrowserResultRows: View {
    let preview: BrowserPreview
    let open: () -> Void
    @BighelpThemeReader private var theme

    private var photoSize: CGSize {
        #if targetEnvironment(macCatalyst)
        if preview.kind == "shopping" { return CGSize(width: 120, height: 104) }
        #endif
        return CGSize(width: 72, height: 80)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let frame = thumbnail(preview.frame, size: 800) {
                Button(action: open) {
                    Image(uiImage: frame).resizable().scaledToFill()
                        .frame(maxWidth: .infinity).frame(height: 220, alignment: .top)
                        .clipShape(.rect(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open browser")
                .accessibilityIdentifier("browser.preview")
            }
            ForEach(Array(preview.rows.enumerated()), id: \.offset) { index, row in
                if let url = row.destination {
                    if index > 0 { Divider() }
                    Link(destination: url) {
                        HStack(spacing: 12) {
                            if let photo = thumbnail(row.image, size: 200) {
                                Image(uiImage: photo).resizable().scaledToFit()
                                    .frame(width: photoSize.width, height: photoSize.height)
                                    .clipShape(.rect(cornerRadius: 10))
                            } else {
                                Image(systemName: preview.symbol).frame(width: 36, height: 44)
                                    .foregroundStyle(theme.action)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: row.title).font(.bighelp(.subheadline, weight: .semibold)).lineLimit(2)
                                    #if targetEnvironment(macCatalyst)
                                    .fixedSize(horizontal: false, vertical: preview.kind == "shopping")
                                    #endif
                                Text(verbatim: url.host ?? "").font(.bighelp(.caption)).foregroundStyle(theme.secondaryText)
                                if let detail = row.displayDetail {
                                    Text(verbatim: String(detail.prefix(140))).font(.bighelp(.caption)).lineLimit(3)
                                }
                                if let price = row.price, !price.isEmpty {
                                    HStack {
                                        Text(verbatim: String(price.prefix(32))).bold()
                                        if let previous = row.previous, !previous.isEmpty {
                                            Text(verbatim: String(previous.prefix(32))).strikethrough()
                                                .foregroundStyle(theme.secondaryText)
                                        }
                                    }.font(.bighelp(.subheadline))
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "arrow.up.right").font(.bighelp(.caption)).foregroundStyle(theme.secondaryText)
                        }.foregroundStyle(theme.primaryText).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("browser.result.\(index)")
                    if let route = row.route {
                        Link(destination: route) { Label("Route", systemImage: "location.fill").frame(minHeight: 44) }
                    }
                }
            }
        }
    }

    private func thumbnail(_ uri: String?, size: Int) -> UIImage? {
        let prefix = "data:image/jpeg;base64,"
        guard let uri, uri.hasPrefix(prefix), let data = Data(base64Encoded: String(uri.dropFirst(prefix.count))),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: size
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}
