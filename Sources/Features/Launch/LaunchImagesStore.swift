// SPDX-License-Identifier: GPL-3.0-only
//
//  LaunchImagesStore.swift
//  Replaces an app's launch image — the static snapshot iOS shows while the app
//  starts. App snapshots live in private containers or the shared SplashBoard
//  cache. Both locations can contain Apple AAPL/KTX snapshots or PNG/JPEG files.
//

import Foundation
import UIKit
import CoreGraphics
import ImageIO

// MARK: - Model

struct LaunchImageApp: Identifiable, Hashable {
    let bundleID: String
    let name: String
    var id: String { bundleID }
}

struct LaunchImageSlot: Identifiable, Hashable {
    let path: String              // full absolute path to the launch image file
    let fileName: String          // last path component for display
    let width: Int                // pixel size of the original
    let height: Int
    let bytes: Int64
    let isSystemSnapshot: Bool
    let groupName: String
    var id: String { path }
    var isDownscaled: Bool { (path as NSString).deletingLastPathComponent.hasSuffix("/downscaled") }
    var canReplace: Bool { width > 0 && height > 0 }

}

enum LaunchImagesError: LocalizedError {
    case noImages, encodeFailed, tooLarge, notFound, unsupportedFormat, verificationFailed

    var errorDescription: String? {
        switch self {
        case .noImages:     return L("No launch images found. Open the app once, then come back here.")
        case .encodeFailed: return L("This image could not be used. Choose another image.")
        case .tooLarge:     return L("The image is too large to replace this launch snapshot.")
        case .notFound:     return L("That launch snapshot no longer exists.")
        case .unsupportedFormat: return L("This device cannot encode the original snapshot format.")
        case .verificationFailed: return L("The replacement could not be verified. The original backup is available.")
        }
    }
}

// MARK: - Store

enum LaunchImagesStore {

    private static let maxImageBytes = 24 * 1024 * 1024
    private static let imageExtensions: Set<String> = ["ktx", "png", "jpg", "jpeg"]

    private static var backupRoot: URL {
        let base = try? FileManager.default.url(for: .applicationSupportDirectory,
                                                in: .userDomainMask, appropriateFor: nil, create: true)
        let folder = (base ?? URL(fileURLWithPath: NSTemporaryDirectory()))
            .appendingPathComponent("Samae/LaunchImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // MARK: - App discovery

    struct Match: Identifiable {
        let app: LaunchImageApp
        let slots: [LaunchImageSlot]
        var id: String { app.id }
    }

    struct ScanResult {
        let matches: [Match]
        let unavailableCount: Int
    }

    private static let sharedRoot = "/private/var/mobile/Library/SplashBoard/Snapshots"

    static func scanInstalled(progress: (Int, Int) -> Void) throws -> ScanResult {
        let names = AppCatalog.nameByBundleID()
        let userIDs = Set(names.keys.filter { isBundleID($0) && !$0.hasPrefix("com.apple.") })
        let shared: [String]
        var unavailable = 0
        do {
            shared = try sharedBundleIDs(at: sharedRoot, requestAccess: true)
        } catch {
            shared = []
            unavailable += 1
        }

        let ids = userIDs.union(shared)
        let apps = ids.map { LaunchImageApp(bundleID: $0, name: names[$0] ?? displayName($0)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        progress(0, apps.count)
        let index: [String: [String]]
        do {
            index = userIDs.isEmpty ? [:] : try ContainerLookup.readableContainers(
                at: ContainerLookup.dataRoot, knownApps: userIDs
            )
        } catch {
            index = [:]
        }
        let sharedIDs = Set(shared)
        var matches: [Match] = []
        for (offset, app) in apps.enumerated() {
            try Task.checkCancellation()
            let containers = index[app.bundleID, default: []]
            var found: [LaunchImageSlot] = []
            var limited = userIDs.contains(app.bundleID) && containers.isEmpty
            if sharedIDs.contains(app.bundleID) {
                do {
                    found += try sharedSlots(for: app.bundleID, at: sharedRoot)
                } catch {
                    limited = true
                }
            }
            for container in containers {
                do {
                    found += try privateSlots(in: container, bundleID: app.bundleID)
                } catch {
                    limited = true
                }
            }
            if limited { unavailable += 1 }
            let slots = sortedSlots(found)
            if !slots.isEmpty { matches.append(Match(app: app, slots: slots)) }
            progress(offset + 1, apps.count)
        }
        return ScanResult(matches: matches, unavailableCount: unavailable)
    }

    static func slots(for app: LaunchImageApp, previouslyFound: [LaunchImageSlot] = []) throws -> [LaunchImageSlot] {
        var found: [LaunchImageSlot] = []
        var readError: Error?
        if app.bundleID.hasPrefix("com.apple.") {
            do {
                try? SamaeAccessCore.grant(sharedRoot)
                found = try sharedSlots(for: app.bundleID, at: sharedRoot)
            } catch {
                readError = error
            }
        } else {
            // Keep every private container already discovered by the full scan.
            let previousContainers = previouslyFound.compactMap { slot in
                slot.path.range(of: "/Library/SplashBoard/Snapshots/").map { String(slot.path[..<$0.lowerBound]) }
            }
            let current = ContainerLookup.dataContainer(forApp: app.bundleID)
            for container in Set(previousContainers + [current].compactMap { $0 }) {
                do { found += try privateSlots(in: container, bundleID: app.bundleID) }
                catch { readError = error }
            }
        }
        if found.isEmpty, let readError { throw readError }
        return sortedSlots(found)
    }

    static func sharedBundleIDs(at root: String, requestAccess: Bool = false) throws -> [String] {
        if requestAccess { try? SamaeAccessCore.grant(root) }
        return try entries(in: root).filter { id in
            id.hasPrefix("com.apple.") && isBundleID(id) && isDirectory(root + "/" + id)
        }
    }

    static func sharedSlots(for bundleID: String, at root: String) throws -> [LaunchImageSlot] {
        guard isBundleID(bundleID), bundleID.hasPrefix("com.apple.") else { return [] }
        let appFolder = root + "/" + bundleID
        guard isDirectory(appFolder) else { return [] }
        var slots = try readSlots(in: appFolder, group: "", isSystem: true)
        for name in try entries(in: appFolder) where name != "downscaled" {
            let folder = appFolder + "/" + name
            guard isDirectory(folder) else { continue }
            slots += try readSlots(in: folder, group: name, isSystem: true)
            let scaled = folder + "/downscaled"
            if isDirectory(scaled) { slots += try readSlots(in: scaled, group: name, isSystem: true) }
        }
        let scaled = appFolder + "/downscaled"
        if isDirectory(scaled) { slots += try readSlots(in: scaled, group: "", isSystem: true) }
        return sortedSlots(slots)
    }

    private static func privateSlots(in container: String, bundleID: String) throws -> [LaunchImageSlot] {
        let root = container + "/Library/SplashBoard/Snapshots"
        let folder = root + "/\(bundleID) - {DEFAULT GROUP}"
        let containerURL = URL(fileURLWithPath: container).resolvingSymlinksInPath()
        guard URL(fileURLWithPath: folder).resolvingSymlinksInPath().path.hasPrefix(containerURL.path + "/")
        else { return [] }
        return try readSlots(in: folder, group: "", isSystem: false)
    }

    private static func entries(in folder: String) throws -> [String] {
        do { return try FileManager.default.contentsOfDirectory(atPath: folder).filter { !$0.hasPrefix(".") } }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return []
        }
    }

    private static func isDirectory(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
    }

    private static func isBundleID(_ value: String) -> Bool {
        value.contains(".") && value.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [45, 46, 95].contains($0)
        }
    }

    private static func displayName(_ bundleID: String) -> String {
        switch bundleID {
        case "com.apple.Preferences": return L("Settings")
        case "com.apple.camera": return L("Camera")
        case "com.apple.mobileslideshow": return L("Photos")
        case "com.apple.Spotlight": return L("Spotlight")
        default: return bundleID
        }
    }

    private static func sortedSlots(_ slots: [LaunchImageSlot]) -> [LaunchImageSlot] {
        var seen = Set<String>()
        return slots.filter { seen.insert($0.path).inserted }.sorted {
            if $0.isDownscaled != $1.isDownscaled { return !$0.isDownscaled }
            return $0.path < $1.path
        }
    }

    private static func readSlots(in dir: String, group: String, isSystem: Bool) throws -> [LaunchImageSlot] {
        var slots: [LaunchImageSlot] = []
        for name in try entries(in: dir) {
            guard imageExtensions.contains((name as NSString).pathExtension.lowercased()) else { continue }
            let full = dir + "/" + name
            var info = stat()
            guard lstat(full, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size > 0,
                  info.st_size <= maxImageBytes,
                  let data = try? Data(contentsOf: URL(fileURLWithPath: full), options: .mappedIfSafe)
            else { continue }
            let bounds = (try? dimensions(data)) ?? (0, 0)
            slots.append(LaunchImageSlot(path: full, fileName: name, width: bounds.0, height: bounds.1,
                                        bytes: Int64(info.st_size), isSystemSnapshot: isSystem, groupName: group))
        }
        return slots
    }

    private static func isAppleSnapshot(_ data: Data) -> Bool {
        data.starts(with: [0x41, 0x41, 0x50, 0x4c, 0x0d, 0x0a, 0x1a, 0x0a])
    }

    /// Decodes only the visible row's preview, outside the main actor.
    static func previewImage(for slot: LaunchImageSlot, maximumSize: Int = 280) -> UIImage? {
        guard !Task.isCancelled, let bytes = try? readSnapshot(slot) else { return nil }
        if let source = CGImageSourceCreateWithData(bytes as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
           let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
               kCGImageSourceCreateThumbnailFromImageAlways: true,
               kCGImageSourceCreateThumbnailWithTransform: true,
               kCGImageSourceThumbnailMaxPixelSize: maximumSize,
               kCGImageSourceShouldCacheImmediately: true
           ] as CFDictionary) {
            return UIImage(cgImage: thumbnail)
        }
        if isAppleSnapshot(bytes) {
            guard let image = try? SnapshotATX.image(bytes) else { return nil }
            let ratio = min(1, Double(maximumSize) / Double(max(image.width, image.height)))
            let width = max(1, Int(Double(image.width) * ratio))
            let height = max(1, Int(Double(image.height) * ratio))
            guard let colorSpace = image.colorSpace,
                  let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: colorSpace,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return context.makeImage().map { UIImage(cgImage: $0) }
        }
        return nil
    }

    private static func readSnapshot(_ slot: LaunchImageSlot) throws -> Data {
        var info = stat()
        let url = URL(fileURLWithPath: slot.path)
        guard lstat(slot.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size > 0, info.st_size <= maxImageBytes,
              normalizedVarPath(url.resolvingSymlinksInPath().path) == normalizedVarPath(url.path)
        else { throw LaunchImagesError.notFound }
        return try Data(contentsOf: url, options: .mappedIfSafe)
    }

    private static func normalizedVarPath(_ path: String) -> String {
        // Foundation may return /var even when the scan used /private/var.
        path == "/private/var" || path.hasPrefix("/private/var/") ? String(path.dropFirst(8)) : path
    }

    // MARK: - Apply / Restore

    /// Preserves the original snapshot format and dimensions, including when a
    /// previous build left PNG data in a snapshot with a saved AAPL original.
    static func apply(_ photo: Data, to slot: LaunchImageSlot, in app: LaunchImageApp) throws {
        SamaeLog.shared.append("[launch] store.apply \(app.bundleID) \(slot.fileName) \(slot.width)x\(slot.height)")
        let original = try readSnapshot(slot)
        let (width, height) = try dimensions(original)
        guard (width, height) == (slot.width, slot.height) else { throw LaunchImagesError.notFound }
        let backup = backupURL(for: slot, bundleID: app.bundleID)
        let formatSource = (try? Data(contentsOf: backup, options: .mappedIfSafe)) ?? original
        let type = try imageType(formatSource)
        let encoded = try render(photo, width: width, height: height, type: type)
        SamaeLog.shared.append("[launch] rendered \(encoded.count) bytes (limit \(maxImageBytes))")
        guard encoded.count <= maxImageBytes else { throw LaunchImagesError.tooLarge }
        try backupIfNeeded(original, slot: slot, bundleID: app.bundleID)
        try SamaeAccessCore.write(slot.path, encoded)
        guard try readSnapshot(slot) == encoded else { throw LaunchImagesError.verificationFailed }
        SamaeLog.shared.append("[launch] wrote \(encoded.count) bytes to \(slot.path)")
    }

    static func restore(_ slot: LaunchImageSlot, in app: LaunchImageApp) throws {
        let url = backupURL(for: slot, bundleID: app.bundleID)
        guard FileManager.default.fileExists(atPath: url.path) else { throw LaunchImagesError.notFound }
        _ = try readSnapshot(slot)
        try SamaeAccessCore.write(slot.path, try Data(contentsOf: url))
    }

    static func hasBackup(for slot: LaunchImageSlot, in app: LaunchImageApp) -> Bool {
        FileManager.default.fileExists(atPath: backupURL(for: slot, bundleID: app.bundleID).path)
    }

    static func clearBackup(for slot: LaunchImageSlot, in app: LaunchImageApp) {
        try? FileManager.default.removeItem(at: backupURL(for: slot, bundleID: app.bundleID))
    }

    /// Deletes one launch-snapshot file. iOS recreates it on the app's next
    /// launch. The kept backup for that slot is cleared too.
    static func delete(_ slot: LaunchImageSlot, in app: LaunchImageApp) throws {
        _ = try readSnapshot(slot)
        try SamaeAccessCore.remove(slot.path)
        clearBackup(for: slot, in: app)
    }

    /// Deletes every launch-snapshot file for an app. Returns how many were
    /// removed. iOS recreates them the next time the app launches.
    @discardableResult
    static func deleteAll(for app: LaunchImageApp, previouslyFound: [LaunchImageSlot]) throws -> Int {
        let found = try slots(for: app, previouslyFound: previouslyFound)
        var count = 0
        for slot in found {
            do { try delete(slot, in: app); count += 1 } catch { continue }
        }
        return count
    }

    // MARK: - Backups

    private static func backupURL(for slot: LaunchImageSlot, bundleID: String) -> URL {
        let folder = backupRoot.appendingPathComponent(bundleID, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(pathHash(slot.path) + "_" + slot.fileName)
    }

    private static func backupIfNeeded(_ original: Data, slot: LaunchImageSlot, bundleID: String) throws {
        let url = backupURL(for: slot, bundleID: bundleID)
        if FileManager.default.fileExists(atPath: url.path) { return }
        try original.write(to: url, options: .atomic)
    }

    private static func pathHash(_ s: String) -> String {
        var hash: UInt64 = 1469598103934665603
        for b in s.utf8 { hash = (hash ^ UInt64(b)) &* 1099511628211 }
        return String(hash, radix: 16)
    }

    // MARK: - Image dimensions & rendering (ports GestaltX's AAPL/KTX handling)

    /// Pixel size of a launch image. AAPL (Apple's KTX-like launch container)
    /// stores width/height in its HEAD chunk; everything else goes through
    /// ImageIO.
    private static func dimensions(_ data: Data) throws -> (Int, Int) {
        let width: Int, height: Int
        if data.count >= 48, isAppleSnapshot(data) {
            func word(_ offset: Int) -> Int {
                data[offset..<(offset + 4)].enumerated().reduce(0) { $0 | Int($1.element) << ($1.offset * 8) }
            }
            guard data[12..<16] == Data("HEAD".utf8), word(16) == 1 else { throw LaunchImagesError.encodeFailed }
            width = word(40); height = word(44)
        } else {
            guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let w = props[kCGImagePropertyPixelWidth] as? Int,
                  let h = props[kCGImagePropertyPixelHeight] as? Int else { throw LaunchImagesError.encodeFailed }
            width = w; height = h
        }
        guard width > 0, height > 0, width <= 4096, height <= 4096 else { throw LaunchImagesError.encodeFailed }
        return (width, height)
    }

    private static func imageType(_ data: Data) throws -> String {
        if isAppleSnapshot(data) { return "com.apple.atx" }
        if data.starts(with: [0xAB, 0x4B, 0x54, 0x58, 0x20, 0x31, 0x31, 0xBB, 0x0D, 0x0A, 0x1A, 0x0A]) {
            return "org.khronos.ktx"
        }
        if data.starts(with: [0xAB, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB, 0x0D, 0x0A, 0x1A, 0x0A]) {
            return "org.khronos.ktx2"
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) else { throw LaunchImagesError.unsupportedFormat }
        return type as String
    }

    /// Aspect-fills `photo` into `width`×`height` on a black background and
    /// encodes it in the requested snapshot format.
    private static func render(_ photo: Data, width: Int, height: Int, type: String) throws -> Data {
        guard width > 0, height > 0, width <= 4096, height <= 4096,
              let source = CGImageSourceCreateWithData(photo as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: max(width, height),
                  kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw LaunchImagesError.encodeFailed
        }
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let scale = max(CGFloat(width) / CGFloat(image.width), CGFloat(height) / CGFloat(image.height))
        let w = CGFloat(image.width) * scale, h = CGFloat(image.height) * scale
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: (CGFloat(width) - w) / 2, y: (CGFloat(height) - h) / 2, width: w, height: h))
        guard let result = context.makeImage() else { throw LaunchImagesError.encodeFailed }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, type as CFString, 1, nil) else {
            throw LaunchImagesError.unsupportedFormat
        }
        CGImageDestinationAddImage(dest, result, nil)
        guard CGImageDestinationFinalize(dest) else { throw LaunchImagesError.encodeFailed }
        let encoded = out as Data
        guard try imageType(encoded) == type, try dimensions(encoded) == (width, height) else {
            throw LaunchImagesError.encodeFailed
        }
        return encoded
    }
}
