// SPDX-License-Identifier: GPL-3.0-only

import Compression
import CoreGraphics
import ImageIO
import Metal
import Photos
import SQLite3
import SwiftUI
import UIKit

private enum WallpaperImageKind: CaseIterable, Hashable, Sendable {
    case lock, home, original, portrait

    var title: String {
        switch self {
        case .lock: return L("Lock Screen")
        case .home: return L("Home Screen")
        case .original: return L("Original")
        case .portrait: return L("Portrait Layer Background")
        }
    }

    var symbol: String {
        switch self {
        case .lock: return "lock"
        case .home: return "house"
        case .original: return "photo"
        case .portrait: return "person.crop.rectangle"
        }
    }

    var isSnapshot: Bool { self == .lock || self == .home }

    func matches(_ file: URL) -> Bool {
        let name = file.lastPathComponent.lowercased()
        switch self {
        case .lock: return name.hasSuffix("-lock.atx")
        case .home: return name.hasSuffix("-home.atx")
        case .original: return name == "original.heic"
        case .portrait: return name == "portrait-layer_background.heic"
        }
    }
}

private struct WallpaperImageFile: Identifiable, Hashable, Sendable {
    let url: URL
    let kind: WallpaperImageKind
    let relativePath: String

    var id: URL { url }
    var fileName: String { url.lastPathComponent }
    var pngName: String { url.deletingPathExtension().lastPathComponent + ".png" }
}

private struct WallpaperSnapshotCatalog: Sendable {
    let files: [WallpaperImageFile]
    let version: Int?

    var snapshots: [WallpaperImageFile] { files.filter { $0.kind.isSnapshot } }
    var artwork: [WallpaperImageFile] { files.filter { !$0.kind.isSnapshot } }
}

struct WallpaperSnapshotView: View {
    let poster: SystemPosterRecord
    @State private var catalog: WallpaperSnapshotCatalog?
    @State private var selection: WallpaperImageFile?
    @State private var loading = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if let catalog {
                    if catalog.snapshots.isEmpty {
                        Label(L("No snapshots found for this wallpaper."), systemImage: "photo")
                            .foregroundStyle(.secondary)
                        if catalog.artwork.isEmpty {
                            InstalledPosterThumbnail(poster: poster, contentMode: .fit)
                                .frame(height: 240)
                                .clipShape(.rect(cornerRadius: 20))
                                .accessibilityLabel(L("Wallpaper artwork"))
                        }
                    } else {
                        fileSection(L("Snapshots"), files: catalog.snapshots)
                    }
                    if !catalog.artwork.isEmpty {
                        fileSection(L("Wallpaper artwork"), files: catalog.artwork)
                    }
                } else {
                    ProgressView(L("Preparing snapshots…"))
                        .frame(maxWidth: .infinity, minHeight: 100)
                }
                metadata
            }
            .padding(16)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(L("Snapshots"))
        .navigationBarTitleDisplayMode(.inline)
        .samaeScreen()
        .task(id: poster.id) { await load() }
        .refreshable { await load() }
        .navigationDestination(item: $selection) { file in
            WallpaperImageDetail(file: file)
                .id(file.id)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(L("Refresh"), systemImage: "arrow.clockwise") {
                    Task { await load() }
                }
                .labelStyle(.iconOnly)
                .disabled(loading)
            }
        }
    }

    private var metadata: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let version = catalog?.version {
                LabeledContent(L("Installed version"), value: String(version))
            }
            Text(L("UUID")).font(.subheadline.weight(.semibold))
            Text(poster.uuid)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Button(L("Copy UUID"), systemImage: "doc.on.doc") {
                UIPasteboard.general.string = poster.uuid
                ResultBubbleCenter.shared.show(L("Copied"), kind: .success)
            }
            .buttonStyle(.borderless)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .samaePanel()
    }

    private func fileSection(_ title: String, files: [WallpaperImageFile]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(files) { file in
                Button {
                    selection = file
                } label: {
                    HStack(spacing: 12) {
                        SamaeIconBadge(icon: file.kind.symbol, tint: .indigo, size: 42)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(file.kind.title).font(.headline)
                            Text(file.kind.isSnapshot ? file.fileName : file.relativePath)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.forward")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .samaePanel()
                    .contentShape(.rect(cornerRadius: 18))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        let path = poster.bundlePath
        let worker = Task.detached(priority: .userInitiated) {
            WallpaperSnapshot.scan(bundlePath: path)
        }
        let result = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled else { return }
        catalog = result
    }
}

private struct WallpaperImageContent: Sendable {
    let source: Data?
    let imageData: Data?
    let thumbnail: CGImage?

    static func load(_ file: WallpaperImageFile) -> Self {
        let maxBytes = (file.kind.isSnapshot ? 32 : 128) * 1024 * 1024
        let source = WallpaperSnapshot.readFile(file.url, maxBytes: maxBytes)
        let imageData = file.kind.isSnapshot
            ? source.flatMap { try? SnapshotATX.png($0) }
            : source
        let thumbnail = imageData.flatMap { data -> CGImage? in
            guard let image = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600,
            ]
            return CGImageSourceCreateThumbnailAtIndex(image, 0, options as CFDictionary)
        }
        return Self(source: source, imageData: imageData, thumbnail: thumbnail)
    }
}

private struct WallpaperImageDetail: View {
    let file: WallpaperImageFile
    @State private var content: WallpaperImageContent?
    @State private var busy = false
    @State private var export: TemporaryExport?
    @State private var message: String?
    @State private var saved = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let thumbnail = content?.thumbnail {
                    Image(thumbnail, scale: 1, label: Text(file.kind.title))
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 500, maxHeight: 540)
                        .clipShape(.rect(cornerRadius: 22))
                } else if let content {
                    ContentUnavailableView {
                        Label(file.kind.title, systemImage: file.kind.symbol)
                    } description: {
                        if file.kind.isSnapshot && content.source != nil {
                            Text(L("This snapshot could not be rendered, but the original .atx file can still be downloaded."))
                        } else {
                            Text(L("Some files or snapshots couldn’t be read or decoded."))
                        }
                    }
                } else {
                    ProgressView(L("Preparing snapshots…"))
                        .frame(maxWidth: .infinity, minHeight: 220)
                }

                if let content {
                    actions(content)
                }
                Text(file.relativePath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .padding(16)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(file.kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .samaeScreen()
        .task(id: file.id) {
            let selectedFile = file
            let worker = Task.detached(priority: .userInitiated) {
                WallpaperImageContent.load(selectedFile)
            }
            let loaded = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            if !Task.isCancelled { content = loaded }
        }
        .sheet(item: $export) { ShareSheet(export: $0) }
    }

    private func actions(_ content: WallpaperImageContent) -> some View {
        VStack(spacing: 8) {
            if let data = content.imageData, content.thumbnail != nil {
                action(L("Save to Photos"), icon: "photo.badge.arrow.down", prominent: true) {
                    save(data)
                }
                if file.kind.isSnapshot {
                    action(L("Download PNG"), icon: "arrow.down.to.line") {
                        download(data, name: file.pngName)
                    }
                }
            }
            if let data = content.source {
                action(file.kind.isSnapshot ? L("Download .atx") : L("Download"), icon: "arrow.down.to.line") {
                    download(data, name: file.fileName)
                }
            }
            if busy {
                ProgressView()
            }
            if let message {
                Label(message, systemImage: saved ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(saved ? Color.green : Color.secondary)
            }
        }
    }

    private func action(_ title: String, icon: String, prominent: Bool = false,
                        perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 46)
                .padding(.horizontal, 12)
                .samaeActionSurface(prominent: prominent)
                .contentShape(.rect(cornerRadius: 15))
        }
        .buttonStyle(.plain)
        .disabled(busy || export != nil)
    }

    private func download(_ data: Data, name: String) {
        guard !busy, export == nil else { return }
        busy = true
        message = nil
        Task {
            defer { busy = false }
            do {
                export = try await Task.detached(priority: .userInitiated) {
                    try TemporaryExport(data: data, name: name)
                }.value
            } catch {
                saved = false
                message = error.localizedDescription
            }
        }
    }

    private func save(_ data: Data) {
        guard !busy, export == nil else { return }
        busy = true
        message = nil
        saved = false
        Task {
            defer { busy = false }
            let authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard authorization == .authorized || authorization == .limited else {
                message = L("Allow Photos access in Settings to save this image.")
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    let request = PHAssetCreationRequest.forAsset()
                    request.addResource(with: .photo, data: data, options: nil)
                }
                saved = true
                message = L("Image saved to Photos.")
            } catch {
                message = error.localizedDescription
            }
        }
    }
}

private enum WallpaperSnapshot {
    static func scan(bundlePath: String) -> WallpaperSnapshotCatalog {
        guard !bundlePath.isEmpty else { return WallpaperSnapshotCatalog(files: [], version: nil) }
        let bundleURL = URL(fileURLWithPath: bundlePath, isDirectory: true)
        try? SamaeAccessCore.grant(bundlePath)
        let versions = versionDirectories(in: bundleURL)
        var matches: [WallpaperImageKind: [URL]] = [:]

        // Look in the newest version first, falling back per image kind.
        for (_, folder) in versions {
            guard !Task.isCancelled else { break }
            try? SamaeAccessCore.grant(folder.path)
            let candidates = files(in: folder)
            for kind in WallpaperImageKind.allCases where matches[kind] == nil {
                let found = candidates.filter { kind.matches($0) }
                if kind.isSnapshot, let newest = found.sorted(by: newer).first {
                    matches[kind] = [newest]
                } else if !found.isEmpty {
                    matches[kind] = found.sorted { $0.path < $1.path }
                }
            }
            if matches.count == WallpaperImageKind.allCases.count { break }
        }
        let prefix = bundleURL.path + "/"
        let entries = WallpaperImageKind.allCases.flatMap { kind in
            (matches[kind] ?? []).map { file in
                let relative = file.path.hasPrefix(prefix) ? String(file.path.dropFirst(prefix.count)) : file.path
                return WallpaperImageFile(url: file, kind: kind, relativePath: relative)
            }
        }
        return WallpaperSnapshotCatalog(files: entries, version: versions.first?.0)
    }

    private static func versionDirectories(in bundleURL: URL) -> [(Int, URL)] {
        let fm = FileManager.default
        let root = bundleURL.appendingPathComponent("versions", isDirectory: true)
        try? SamaeAccessCore.grant(root.path)
        var found: [(Int, URL)] = []
        if let names = try? fm.contentsOfDirectory(atPath: root.path) {
            for name in names {
                guard let version = Int(name) else { continue }
                let folder = root.appendingPathComponent(name, isDirectory: true)
                var isDirectory: ObjCBool = false
                guard fm.fileExists(atPath: folder.path, isDirectory: &isDirectory),
                      isDirectory.boolValue else { continue }
                found.append((version, folder))
            }
        }
        if found.isEmpty {
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: bundleURL.path, isDirectory: &isDirectory),
               isDirectory.boolValue {
                found = [(0, bundleURL)]
            }
        }
        return found.sorted { $0.0 > $1.0 }
    }

    private static func files(in folder: URL) -> [URL] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
                                         .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var out: [URL] = []
        for case let file as URL in enumerator {
            guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink == false else { continue }
            out.append(file)
        }
        return out
    }

    private static func newer(_ lhs: URL, _ rhs: URL) -> Bool {
        let l = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        let r = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        if l != r { return l > r }
        return lhs.lastPathComponent > rhs.lastPathComponent
    }

    static func readFile(_ file: URL, maxBytes: Int) -> Data? {
        guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey,
                                                              .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink == false,
              let size = values.fileSize, size > 0, size <= maxBytes else { return nil }
        try? SamaeAccessCore.grant(file.path)
        return (try? Data(contentsOf: file)).flatMap { $0.count == size ? $0 : nil }
    }

    static func homePreview(in configuration: URL) -> CGImage? {
        try? SamaeAccessCore.grant(configuration.path)
        for (_, version) in versionDirectories(in: configuration) {
            guard !Task.isCancelled else { return nil }
            try? SamaeAccessCore.grant(version.path)
            let snapshots = (try? FileManager.default.contentsOfDirectory(
                at: version, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]
            )) ?? []
            for file in snapshots.filter({ WallpaperImageKind.home.matches($0) }).sorted(by: newer) {
                guard let raw = readFile(file, maxBytes: 32 * 1024 * 1024),
                      let image = try? SnapshotATX.image(raw) else { continue }
                let scale = min(1, 1200.0 / Double(max(image.width, image.height)))
                guard scale < 1 else { return image }
                let width = max(1, Int(Double(image.width) * scale))
                let height = max(1, Int(Double(image.height) * scale))
                guard let colorSpace = image.colorSpace,
                      let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: colorSpace,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
                context.interpolationQuality = .high
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return context.makeImage()
            }
        }
        return nil
    }
}

enum ActiveHomeWallpaper {
    static func preview(containerPath: String) -> CGImage? {
        guard !containerPath.isEmpty, !Task.isCancelled else { return nil }
        let version = PBExtensionTarget.resolveStoreVersion(in: containerPath)
        let root = URL(fileURLWithPath: containerPath, isDirectory: true)
            .appendingPathComponent("Library/Application Support/PRBPosterExtensionDataStore")
            .appendingPathComponent(version, isDirectory: true)
        let database = root.appendingPathComponent("PBFPosterExtensionDataStoreSQLiteDatabase.sqlite3")
        guard let selected = selectedConfiguration(in: database), !Task.isCancelled else { return nil }
        let configuration = root.appendingPathComponent("Extensions", isDirectory: true)
            .appendingPathComponent(selected.provider, isDirectory: true)
            .appendingPathComponent("configurations", isDirectory: true)
            .appendingPathComponent(selected.uuid, isDirectory: true)
        return WallpaperSnapshot.homePreview(in: configuration)
    }

    static func selectedConfiguration(in database: URL) -> (uuid: String, provider: String)? {
        var connection: OpaquePointer?
        let code = sqlite3_open_v2(database.path, &connection, SQLITE_OPEN_READONLY, nil)
        defer { if let connection { sqlite3_close(connection) } }
        guard code == SQLITE_OK, let connection else { return nil }
        sqlite3_busy_timeout(connection, 250)

        let sql = """
            SELECT attributes.posterUUID, poster.providerId
            FROM posterAttributes AS attributes
            JOIN poster ON poster.UUID = attributes.posterUUID
            WHERE attributes.roleId = 'PRPosterRoleLockScreen'
              AND attributes.attributeIdentifier = 'SELECTED'
            LIMIT 2
            """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW,
              let uuidText = sqlite3_column_text(statement, 0),
              let providerText = sqlite3_column_text(statement, 1) else { return nil }
        let uuid = String(cString: uuidText)
        let provider = String(cString: providerText)
        guard sqlite3_step(statement) == SQLITE_DONE,
              UUID(uuidString: uuid) != nil,
              !provider.isEmpty, provider != ".", provider != "..", !provider.contains("/") else { return nil }
        return (uuid, provider)
    }
}

// ATX container framing and tile layout are documented by atx-core.
// https://docs.rs/atx-core/latest/atx_core/
enum SnapshotATX {
    private static let signature = Data([0x41, 0x41, 0x50, 0x4C, 0x0D, 0x0A, 0x1A, 0x0A])
    private static let blockBytes = 16
    private static let blockEdge = 4
    private static let tileBlocks = 32
    private static let tileEdge = blockEdge * tileBlocks

    static func png(_ bytes: Data) throws -> Data {
        try ThemeImages.encoded(image(bytes))
    }

    static func image(_ bytes: Data) throws -> CGImage {
        let (width, height, tag, payload) = try parse(bytes)
        let tiled = tag != "LZFS"
        let edge = tiled ? tileEdge : blockEdge
        let blocksWide = ((width + edge - 1) / edge) * (edge / blockEdge)
        let blocksHigh = ((height + edge - 1) / edge) * (edge / blockEdge)
        let byteCount = blocksWide * blocksHigh * blockBytes
        let renderer = try Renderer()
        let pixels: Data
        if tiled {
            guard payload.count >= byteCount else { throw CocoaError(.fileReadCorruptFile) }
            let first = try renderer.decode(detile(payload, wide: blocksWide, high: blocksHigh, swapped: false),
                                            wide: blocksWide, high: blocksHigh, width: width, height: height)
            let second = try renderer.decode(detile(payload, wide: blocksWide, high: blocksHigh, swapped: true),
                                             wide: blocksWide, high: blocksHigh, width: width, height: height)
            pixels = seamScore(first, width, height) <= seamScore(second, width, height) ? first : second
        } else {
            // An extra byte lets the decoder distinguish exact output from truncation.
            var linear = Data(count: byteCount + 1)
            let count = linear.withUnsafeMutableBytes { dest in
                payload.withUnsafeBytes { src in
                    compression_decode_buffer(dest.bindMemory(to: UInt8.self).baseAddress!, byteCount + 1,
                                              src.bindMemory(to: UInt8.self).baseAddress!, payload.count, nil, COMPRESSION_LZFSE)
                }
            }
            guard count == byteCount else { throw CocoaError(.fileReadCorruptFile) }
            pixels = try renderer.decode(linear, wide: blocksWide, high: blocksHigh, width: width, height: height)
        }
        guard let provider = CGDataProvider(data: pixels as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: colorSpace,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return image
    }

    private static func parse(_ bytes: Data) throws -> (Int, Int, String, Data) {
        guard bytes.starts(with: signature) else { throw CocoaError(.fileReadCorruptFile) }
        func word(at offset: Int) -> Int {
            bytes.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self))) }
        }
        var geometry: (Int, Int)?
        var texture: (String, Data)?
        var cursor = signature.count
        while cursor <= bytes.count - 8 {
            let size = word(at: cursor)
            let tag = String(decoding: bytes[cursor + 4..<cursor + 8], as: UTF8.self)
            let start = cursor + 8
            guard size <= bytes.count - start else { throw CocoaError(.fileReadCorruptFile) }
            let end = start + size
            if tag == "HEAD", size >= 0x54, geometry == nil {
                let width = word(at: start + 0x18)
                let height = word(at: start + 0x1C)
                let format = (word(at: start + 0x4C), word(at: start + 0x50))
                guard (1...8192).contains(width), (1...8192).contains(height),
                      width * height <= 16_000_000, [(3, 5), (1, 1), (3, 1)].contains(where: { $0 == format }) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                geometry = (width, height)
            } else if ["astc", "ASTC", "LZFS"].contains(tag), size > 4, texture == nil {
                texture = (tag, bytes.subdata(in: start + 4..<end))
            }
            cursor = end
        }
        guard let (width, height) = geometry, let (tag, payload) = texture else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return (width, height, tag, payload)
    }

    private static func detile(_ src: Data, wide: Int, high: Int, swapped: Bool) -> Data {
        let tileOffsets = (0..<tileBlocks * tileBlocks).map { index in
            var x = 0
            var y = 0
            for bit in 0..<5 {
                x |= ((index >> (bit * 2)) & 1) << bit
                y |= ((index >> (bit * 2 + 1)) & 1) << bit
            }
            return swapped ? x * wide + y : y * wide + x
        }
        var linear = Data(count: wide * high * blockBytes)
        linear.withUnsafeMutableBytes { dest in
            src.withUnsafeBytes { source in
                var offset = 0
                for row in stride(from: 0, to: high, by: tileBlocks) {
                    for column in stride(from: 0, to: wide, by: tileBlocks) {
                        let tile = row * wide + column
                        for block in tileOffsets {
                            dest.baseAddress!.advanced(by: (tile + block) * blockBytes)
                                .copyMemory(from: source.baseAddress!.advanced(by: offset), byteCount: blockBytes)
                            offset += blockBytes
                        }
                    }
                }
            }
        }
        return linear
    }

    private static func seamScore(_ pixels: Data, _ width: Int, _ height: Int) -> Int {
        pixels.withUnsafeBytes { bytes in
            let rgba = bytes.bindMemory(to: UInt8.self)
            func luma(_ pixel: Int) -> Int {
                let offset = pixel * 4
                return Int(rgba[offset]) * 299 + Int(rgba[offset + 1]) * 587 + Int(rgba[offset + 2]) * 114
            }
            var score = 0
            for x in stride(from: tileEdge, to: width, by: tileEdge) {
                for y in 0..<height {
                    let i = y * width + x
                    score += abs(luma(i) - luma(i - 1))
                }
            }
            for y in stride(from: tileEdge, to: height, by: tileEdge) {
                for x in 0..<width {
                    let i = y * width + x
                    score += abs(luma(i) - luma(i - width))
                }
            }
            return score
        }
    }

    private struct Renderer {
        let device: MTLDevice
        let queue: MTLCommandQueue
        let pipeline: MTLComputePipelineState

        init() throws {
            guard let device = MTLCreateSystemDefaultDevice(), device.supportsFamily(.apple2),
                  let queue = device.makeCommandQueue() else { throw CocoaError(.fileReadUnsupportedScheme) }
            let library = try device.makeLibrary(source: """
                #include <metal_stdlib>
                using namespace metal;
                kernel void unpack(texture2d<float, access::sample> input [[texture(0)]],
                                   texture2d<float, access::write> output [[texture(1)]],
                                   uint2 p [[thread_position_in_grid]]) {
                    constexpr sampler nearest(coord::pixel, filter::nearest, address::clamp_to_edge);
                    output.write(input.sample(nearest, float2(p) + 0.5), p);
                }
                """, options: nil)
            guard let kernel = library.makeFunction(name: "unpack") else { throw CocoaError(.fileReadCorruptFile) }
            self.device = device
            self.queue = queue
            pipeline = try device.makeComputePipelineState(function: kernel)
        }

        func decode(_ blocks: Data, wide: Int, high: Int, width: Int, height: Int) throws -> Data {
            let inputWidth = wide * SnapshotATX.blockEdge
            let inputHeight = high * SnapshotATX.blockEdge
            let input = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .astc_4x4_ldr, width: inputWidth,
                                                                 height: inputHeight, mipmapped: false)
            input.storageMode = .shared
            input.usage = .shaderRead
            let output = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width,
                                                                  height: height, mipmapped: false)
            output.storageMode = .shared
            output.usage = .shaderWrite
            guard let source = device.makeTexture(descriptor: input), let target = device.makeTexture(descriptor: output),
                  let command = queue.makeCommandBuffer(), let compute = command.makeComputeCommandEncoder() else {
                throw CocoaError(.fileReadCorruptFile)
            }
            blocks.withUnsafeBytes {
                source.replace(region: MTLRegionMake2D(0, 0, inputWidth, inputHeight), mipmapLevel: 0,
                               withBytes: $0.baseAddress!, bytesPerRow: wide * SnapshotATX.blockBytes)
            }
            compute.setComputePipelineState(pipeline)
            compute.setTexture(source, index: 0)
            compute.setTexture(target, index: 1)
            compute.dispatchThreads(MTLSize(width: width, height: height, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            compute.endEncoding()
            command.commit()
            command.waitUntilCompleted()
            guard command.status == .completed else { throw CocoaError(.fileReadCorruptFile) }
            var pixels = Data(count: width * height * 4)
            pixels.withUnsafeMutableBytes {
                target.getBytes($0.baseAddress!, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height),
                                mipmapLevel: 0)
            }
            return pixels
        }
    }
}
