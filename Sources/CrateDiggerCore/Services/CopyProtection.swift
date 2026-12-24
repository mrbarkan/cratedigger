import Foundation

/// Copy-protected MP4 files: FairPlay audiobooks and old iTunes Store songs.
/// The library lists and plays them, but their audio is encrypted, so they
/// cannot be converted, and a file player like PodBox cannot play a copy.
///
/// Told by the sample entry in `moov` (`drms` where a plain file says `mp4a`),
/// never by the file's name. Reading it touches a few box headers, and only
/// the first eight bytes of a file that is not MP4. Call it off the main actor.
public enum CopyProtection {
    /// FairPlay audio, and the common-encryption entry.
    private static let protectedEntries: Set<String> = ["drms", "enca"]

    /// A file that cannot be read, or does not add up, counts as not protected.
    public static func isProtected(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return (try? holdsProtectedTrack(handle)) ?? false
    }

    public static func split(_ tracks: [LoadedTrack]) -> (open: [LoadedTrack], protected: [LoadedTrack]) {
        var result: (open: [LoadedTrack], protected: [LoadedTrack]) = ([], [])
        for track in tracks {
            if isProtected(track.track.fileURL) {
                result.protected.append(track)
            } else {
                result.open.append(track)
            }
        }
        return result
    }

    // MARK: - What is said

    public static func conversionRefusal(_ url: URL) -> String {
        "\u{201C}\(url.lastPathComponent)\u{201D} is copy protected, so CrateDigger cannot convert it. "
            + "Use an unprotected copy."
    }

    public static func sendRefusal(_ url: URL) -> String {
        "\u{201C}\(url.lastPathComponent)\u{201D} is copy protected, so it was not sent: "
            + "the device could not play it. Use an unprotected copy."
    }

    /// For the rest of an album that was to replace another release.
    public static func albumRefusal(_ locked: URL) -> String {
        "\u{201C}\(locked.lastPathComponent)\u{201D} in this album is copy protected, so the album on the device "
            + "was left as it is. To replace it anyway, send the album without that file."
    }

    /// One message for all the files left off a device queue; three are named.
    public static func queueRefusal(_ urls: [URL]) -> String {
        var names = urls.prefix(3).map { "\u{201C}\($0.lastPathComponent)\u{201D}" }.joined(separator: ", ")
        if urls.count > 3 { names += " and \(urls.count - 3) more" }
        return urls.count == 1
            ? "\(names) is copy protected, so it was not queued: the device could not play it. Use an unprotected copy."
            : "\(names) are copy protected, so they were not queued: the device could not play them. Use unprotected copies."
    }

    // MARK: - Reading

    private static func holdsProtectedTrack(_ handle: FileHandle) throws -> Bool {
        let file = 0..<(try handle.seekToEnd())
        // Every MP4 family file opens with `ftyp`.
        guard try boxes(in: file, of: handle, limit: 1).first?.type == "ftyp" else { return false }

        var level = [file]
        for type in ["moov", "trak", "mdia", "minf", "stbl", "stsd"] {
            level = try level.flatMap { try boxes(in: $0, of: handle).filter { $0.type == type }.map(\.body) }
        }
        // `stsd` holds its version, flags and entry count before the entries.
        return try level.contains { body in
            guard body.count > 8 else { return false }
            return try boxes(in: body.lowerBound + 8..<body.upperBound, of: handle)
                .contains { protectedEntries.contains($0.type) }
        }
    }

    /// The boxes in `range`, up to the first that does not fit it.
    private static func boxes(
        in range: Range<UInt64>, of handle: FileHandle, limit: Int = .max
    ) throws -> [(type: String, body: Range<UInt64>)] {
        var found: [(type: String, body: Range<UInt64>)] = []
        var at = range.lowerBound
        while found.count < limit, range.upperBound - at >= 8 {
            try handle.seek(toOffset: at)
            let bytes = [UInt8](try handle.read(upToCount: 16) ?? Data())
            let left = range.upperBound - at
            guard let header = MP4Tags.Box.header(bytes[...]) else { break }
            // No size means the box runs to the end.
            let size = header.size.map { UInt64($0) } ?? left
            guard size >= UInt64(header.headerSize), size <= left else { break }
            found.append((header.type, at + UInt64(header.headerSize)..<at + size))
            at += size
        }
        return found
    }
}

/// Why a copy-protected file was not put on a device.
public struct CopyProtectedFileError: LocalizedError {
    public let url: URL
    public var errorDescription: String? { CopyProtection.sendRefusal(url) }
}
