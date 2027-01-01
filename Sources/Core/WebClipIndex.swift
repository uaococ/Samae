// SPDX-License-Identifier: GPL-3.0-only
//
//  WebClipIndex.swift
//  Resolves Home Screen WebClip slots (32-hex ids like
//  4F89CF47082B4A73BD59BCA0800FB35E) to their real title and icon, read from
//  /var/mobile/Library/WebClips/<id>.webclip/{Info.plist,icon.png} via Terminus.
//
import UIKit

enum WebClipIndex {
    static let dir = "/private/var/mobile/Library/WebClips"
    private static let lock = NSLock()
    private static var map: [String: (title: String, iconPath: String)]?
    private static let iconCache = NSCache<NSString, UIImage>()

    static func index() -> [String: (title: String, iconPath: String)] {
        lock.lock(); defer { lock.unlock() }
        if let m = map { return m }
        var out: [String: (String, String)] = [:]
        let fm = FileManager.default
        try? SamaeAccessCore.grant(dir)
        for entry in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where entry.hasSuffix(".webclip") {
            let id = String(entry.dropLast(".webclip".count)).uppercased()
            let folder = dir + "/" + entry
            try? SamaeAccessCore.grant(folder)
            let infoPath = folder + "/Info.plist"
            let data = ((try? SamaeAccessCore.readOptional(infoPath)) ?? nil) ?? (try? Data(contentsOf: URL(fileURLWithPath: infoPath)))
            var title = ""
            if let data,
               let info = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
                title = (info["Title"] as? String)
                    ?? (info["CFBundleDisplayName"] as? String)
                    ?? (info["Name"] as? String) ?? ""
            }
            out[id] = (title, folder + "/icon.png")
        }
        map = out
        return out
    }

    /// A WebClip's display title, or nil if the id is not a WebClip.
    static func title(for slotID: String) -> String? {
        let t = index()[slotID.uppercased()]?.title
        return (t?.isEmpty == false) ? t : nil
    }

    /// The path to a WebClip's icon.png, or nil if the id is not a WebClip.
    static func iconPath(for slotID: String) -> String? {
        index()[slotID.uppercased()]?.iconPath
    }

    /// Loads (and caches) a WebClip icon PNG from disk.
    static func image(atPath path: String) -> UIImage? {
        let key = path as NSString
        if let img = iconCache.object(forKey: key) { return img }
        let data = ((try? SamaeAccessCore.readOptional(path)) ?? nil) ?? FileManager.default.contents(atPath: path)
        guard let data, let img = UIImage(data: data) else { return nil }
        iconCache.setObject(img, forKey: key)
        return img
    }
}
