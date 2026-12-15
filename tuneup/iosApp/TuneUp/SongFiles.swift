import AVFoundation
import Foundation
import UIKit

/// Downloaded songs as ordinary files in the app's Documents folder, which the Files app shows
/// as On My iPhone → TuneUp. Each file carries its song id in an extended attribute, so a song
/// the user renames or moves to a subfolder is still recognised.
enum SongFiles {
    static let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    private static let idAttribute = "com.sergelen.TuneUp.songID"
    /// The file system allows 255 bytes; leave room for " (2)" and the extension.
    private static let maxNameBytes = 200

    static func url(forPath path: String) -> URL {
        folder.appendingPathComponent(path)
    }

    /// Moves a finished download into the folder as "Artist - Title.m4a".
    /// Returns its path inside the folder, or nil (file left where it was) if that fails.
    static func publish(_ source: URL, id: String, title: String, artists: String) -> String? {
        mark(source, id: id) // Before the move, so the song can be found if the app is closed midway.
        let name = baseName(title: title, artists: artists)
        var path = "\(name).m4a"
        var copy = 2
        while FileManager.default.fileExists(atPath: url(forPath: path).path) {
            if songID(of: url(forPath: path)) == id {
                // A leftover of this same song, e.g. put back from Recently Deleted.
                try? FileManager.default.removeItem(at: url(forPath: path))
                break
            }
            path = "\(name) (\(copy)).m4a"
            copy += 1
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: source, to: url(forPath: path))
            return path
        } catch {
            NSLog("[TuneUpDownload] couldn't move \(id) to the Files folder: \(error.localizedDescription)")
            return nil
        }
    }

    /// Stores the song id on the file, and keeps it out of iCloud backups (it can be re-downloaded).
    static func mark(_ url: URL, id: String) {
        let bytes = Array(id.utf8)
        if setxattr(url.path, idAttribute, bytes, bytes.count, 0, 0) != 0 {
            NSLog("[TuneUpDownload] couldn't tag file for \(id): errno \(errno)")
        }
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    private static func songID(of url: URL) -> String? {
        var buffer = [UInt8](repeating: 0, count: 256)
        let length = getxattr(url.path, idAttribute, &buffer, buffer.count, 0, 0)
        return length > 0 ? String(decoding: buffer[..<length], as: UTF8.self) : nil
    }

    /// Every song in the folder and its subfolders: song id → path inside the folder.
    static func findAll() -> [String: String] {
        guard let enumerator = FileManager.default.enumerator(atPath: folder.path) else { return [:] }
        var found: [String: String] = [:]
        while let path = enumerator.nextObject() as? String {
            if (path as NSString).lastPathComponent.hasPrefix(".") {
                enumerator.skipDescendants() // Includes .Trash, where Files keeps Recently Deleted.
                continue
            }
            if let id = songID(of: url(forPath: path)) { found[id] = path }
        }
        return found
    }

    // MARK: - Names and tags

    static func baseName(title: String, artists: String) -> String {
        // YouTube titles often already start with the artist.
        let full = artists.isEmpty || title.localizedCaseInsensitiveContains(artists) ? title : "\(artists) - \(title)"
        let unsafe = CharacterSet(charactersIn: "/\\:").union(.controlCharacters).union(.newlines)
        var name = full.components(separatedBy: unsafe).joined(separator: "-")
        while name.utf8.count > maxNameBytes { name.removeLast() }
        // A leading dot would hide the file.
        name = String(name.drop { $0 == "." || $0.isWhitespace }).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "Song" : name
    }

    /// Title, artist, album and artwork to store inside the file, for Files and other players.
    static func tags(title: String, artists: String, album: String?, artwork: URL?) -> [AVMetadataItem] {
        func item(_ identifier: AVMetadataIdentifier, _ value: (NSCopying & NSObjectProtocol)?) -> AVMetadataItem? {
            guard let value else { return nil }
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = value
            item.extendedLanguageTag = "und"
            return item
        }
        let cover = artwork
            .flatMap { UIImage(contentsOfFile: $0.path) }
            .flatMap { WidgetBridge.squareThumbnail($0, side: 600) }?
            .jpegData(compressionQuality: 0.85)
        let coverItem = item(.commonIdentifierArtwork, cover as NSData?) as? AVMutableMetadataItem
        coverItem?.dataType = kCMMetadataBaseDataType_JPEG as String
        return [
            item(.commonIdentifierTitle, title as NSString),
            item(.commonIdentifierArtist, artists.isEmpty ? nil : artists as NSString),
            item(.commonIdentifierAlbumName, album.flatMap { $0.isEmpty ? nil : $0 as NSString }),
            coverItem,
        ].compactMap { $0 }
    }
}
