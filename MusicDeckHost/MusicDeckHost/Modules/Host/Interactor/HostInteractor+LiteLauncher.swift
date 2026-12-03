import AppKit
import Foundation
import Combine
import OSLog
import ApplicationServices
@preconcurrency import MultipeerConnectivity
@preconcurrency import Network

extension HostInteractor {
    func openLiteLauncherCustomizer(token: String, peer: MCPeerID) {
        currentLiteLauncherPeer = peer
        liteLauncherCustomizerWindowRequest = UUID()
        commLog("Lite launcher customizer requested: peer=\(peer.displayName), token=\(debugToken(token))")
    }

    func sendLiteAppSlots(to peer: MCPeerID) {
        _ = send(.liteAppSlots(slots: liteAppSlots), to: peer)
        commLog("Lite app slots sent: peer=\(peer.displayName), configured=\(liteAppSlots.filter(\.isConfigured).count)")
    }

    func sendLiteAppIcon(for message: ClientMessage, to peer: MCPeerID) {
        guard let value = message.value, value.isFinite,
              value >= 0, value < Double(LiteAppSlot.slotCount), value.rounded() == value,
              let requestID = message.requestID else { return }
        let index = Int(value)
        let slot = LiteAppSlot.normalized(liteAppSlots)[index]
        let image: String?
        if slot.isConfigured, let target = slot.target, target == message.target {
            // 保存済み画像が低解像度でも、OSにある元のアイコンから取り直します。
            let freshSource = FileManager.default.fileExists(atPath: target) ? iconBase64(forFile: target) : nil
            let source = freshSource ?? slot.iconDataBase64
            image = source.flatMap { Data(base64Encoded: $0) }.flatMap {
                ArtworkImageEncoder.encodeForRemote($0, maxDataLength: 48 * 1024, maxPixelDimension: 256)
            }?.base64EncodedString()
        } else {
            image = nil
        }
        send(.liteAppIcon(slot: LiteAppSlot(slot: index, title: slot.title, target: slot.target,
                                          iconDataBase64: image), requestID: requestID), to: peer)
    }

    func chooseLiteApplication(for slot: Int, appURL: URL) {
        guard (0..<LiteAppSlot.slotCount).contains(slot),
              currentLiteLauncherPeer != nil else {
            return
        }

        let title = appURL.deletingPathExtension().lastPathComponent
        var updatedSlots = liteAppSlots
        updatedSlots[slot] = LiteAppSlot(
            slot: slot,
            title: title.isEmpty ? "App" : title,
            target: appURL.path,
            iconDataBase64: iconBase64(forFile: appURL.path)
        )
        applyLiteAppSlots(updatedSlots)
    }

    func clearLiteApplication(slot: Int) {
        guard (0..<LiteAppSlot.slotCount).contains(slot),
              currentLiteLauncherPeer != nil else {
            return
        }
        var updatedSlots = liteAppSlots
        updatedSlots[slot] = .empty(slot: slot)
        applyLiteAppSlots(updatedSlots)
    }

    func requestConnectionSettingsWindow() {
        connectionSettingsWindowRequest = UUID()
    }

    private func persistLiteAppSlots() {
        do {
            try Self.writeSavedLiteAppSlots(liteAppSlots)
        } catch {
            lastErrorMessage = L10n.tr("Liteアプリ起動ボタンの保存に失敗しました: %@", error.localizedDescription)
            commLog("Lite app slots persistence failed: \(error.localizedDescription)")
        }
    }

    static func loadLiteAppSlots() -> [LiteAppSlot] {
        if let url = try? liteAppSlotsStoreURL(),
           FileManager.default.fileExists(atPath: url.path) {
            guard let slots = try? readSavedLiteAppSlots() else { return LiteAppSlot.emptySlots }
            return LiteAppSlot.normalized(slots)
        }

        // 端末別保存からの移行時は、旧ファイルで先頭に保存された1セットだけを引き継ぐ。
        // 新しい保存形式には端末トークンを含めない。
        guard let migratedSlots = try? readLegacyLiteAppSlots() else {
            let defaultSlots = makeDefaultLiteAppSlots(
                applicationsByName: InstalledApplications.installedApplicationURLsByName(),
                iconProvider: applicationIconBase64(forFile:)
            )
            try? writeSavedLiteAppSlots(defaultSlots)
            return defaultSlots
        }
        let normalizedSlots = LiteAppSlot.normalized(migratedSlots)
        try? writeSavedLiteAppSlots(normalizedSlots)
        return normalizedSlots
    }

    private static func makeDefaultLiteAppSlots(
        applicationsByName: [String: URL],
        iconProvider: (String) -> String?
    ) -> [LiteAppSlot] {
        var configuredSlots: [LiteAppSlot] = []

        for priorityGroup in liteDefaultApplicationPriorityGroups {
            guard configuredSlots.count < liteDefaultConfiguredSlotCount else { break }

            for candidate in priorityGroup {
                let appURL = candidate.searchNames.lazy.compactMap {
                    applicationsByName[InstalledApplications.normalizedApplicationName($0)]
                }.first
                guard let appURL else { continue }

                configuredSlots.append(
                    LiteAppSlot(
                        slot: configuredSlots.count,
                        title: candidate.title,
                        target: appURL.path,
                        iconDataBase64: iconProvider(appURL.path)
                    )
                )
                break
            }
        }

        return LiteAppSlot.normalized(configuredSlots)
    }

    private static func readSavedLiteAppSlots() throws -> [LiteAppSlot] {
        let url = try liteAppSlotsStoreURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([LiteAppSlot].self, from: Data(contentsOf: url))
    }

    private static func readLegacyLiteAppSlots() throws -> [LiteAppSlot] {
        let url = try legacyLiteAppSlotsStoreURL()
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let records = try JSONDecoder().decode(
            [LegacySavedLiteAppSlotsRecord].self,
            from: Data(contentsOf: url)
        )
        return records.first?.slots ?? []
    }

    private static func writeSavedLiteAppSlots(_ slots: [LiteAppSlot]) throws {
        let url = try liteAppSlotsStoreURL()
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try JSONEncoder().encode(LiteAppSlot.normalized(slots)).write(to: url, options: .atomic)
    }

    private static func liteAppSlotsStoreURL() throws -> URL {
        try liteAppSlotsStoreURL(fileName: liteAppSlotsStoreFileName)
    }

    private static func legacyLiteAppSlotsStoreURL() throws -> URL {
        try liteAppSlotsStoreURL(fileName: legacyLiteAppSlotsStoreFileName)
    }

    private static func liteAppSlotsStoreURL(fileName: String) throws -> URL {
        let root = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        let bundleComponent = Bundle.main.bundleIdentifier ?? "MusicDeckLiteOSS"
        return root
            .appendingPathComponent(bundleComponent, isDirectory: true)
            .appendingPathComponent(fileName)
    }

    private static func applicationIconBase64(forFile path: String) -> String? {
        let image = NSWorkspace.shared.icon(forFile: path)
        guard let data = Self.resizedImageData(
            from: image,
            maxPixelDimension: Self.maxApplicationIconPixelDimension,
            fileType: .png,
            compressionFactor: nil
        ) else {
            return nil
        }
        return data.base64EncodedString()
    }

    static func defaultLiteAppSlotsForTesting(
        availableApplications: [String: String]
    ) -> [LiteAppSlot] {
        let applicationsByName = Dictionary(
            availableApplications.map {
                (InstalledApplications.normalizedApplicationName($0.key), URL(fileURLWithPath: $0.value))
            },
            uniquingKeysWith: { _, latest in latest }
        )
        return makeDefaultLiteAppSlots(
            applicationsByName: applicationsByName,
            iconProvider: { _ in nil }
        )
    }

    static func resizedImageData(
        from image: NSImage,
        maxPixelDimension: CGFloat,
        fileType: NSBitmapImageRep.FileType,
        compressionFactor: CGFloat?
    ) -> Data? {
        let largestPixelSize = image.representations.reduce(CGSize.zero) { result, representation in
            let width = CGFloat(representation.pixelsWide)
            let height = CGFloat(representation.pixelsHigh)
            return width * height > result.width * result.height
                ? CGSize(width: width, height: height)
                : result
        }
        let sourceSize = largestPixelSize.width > 0 && largestPixelSize.height > 0
            ? largestPixelSize
            : image.size
        guard sourceSize.width > 0, sourceSize.height > 0 else { return nil }

        let scale = min(1, maxPixelDimension / max(sourceSize.width, sourceSize.height))
        let width = max(1, Int(round(sourceSize.width * scale)))
        let height = max(1, Int(round(sourceSize.height * scale)))
        let preservesAlpha = fileType == .png
        var proposedRect = CGRect(x: 0, y: 0, width: width, height: height)
        guard let sourceImage = image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil),
              let renderedImage = makeRenderedImage(
                sourceImage,
                width: width,
                height: height,
                preservesAlpha: preservesAlpha
              ) else {
            return nil
        }

        let bitmap = NSBitmapImageRep(cgImage: renderedImage)

        var properties: [NSBitmapImageRep.PropertyKey: Any] = [:]
        if let compressionFactor {
            properties[.compressionFactor] = compressionFactor
        }
        return bitmap.representation(using: fileType, properties: properties)
    }

    private static func makeRenderedImage(
        _ sourceImage: CGImage,
        width: Int,
        height: Int,
        preservesAlpha: Bool
    ) -> CGImage? {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let alphaInfo: CGImageAlphaInfo = preservesAlpha ? .premultipliedLast : .noneSkipLast
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.union(CGBitmapInfo(rawValue: alphaInfo.rawValue))
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            return nil
        }

        context.interpolationQuality = .high
        context.draw(sourceImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private func applyLiteAppSlots(_ slots: [LiteAppSlot]) {
        let normalizedSlots = LiteAppSlot.normalized(slots)
        liteAppSlots = normalizedSlots
        persistLiteAppSlots()
        if let peer = currentLiteLauncherPeer {
            sendLiteAppSlots(to: peer)
        }
    }

    func iconBase64(forFile path: String) -> String? {
        Self.applicationIconBase64(forFile: path)
    }
    private struct LegacySavedLiteAppSlotsRecord: Codable {
        let slots: [LiteAppSlot]
    }
}
