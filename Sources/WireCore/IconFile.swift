// The picture shown beside the nickname, read from a file.

import Foundation

public enum IconFile {
    /// What the others receive for each user present: a small picture is enough.
    public static let largestSize = 64 * 1024

    public struct Problem: Error, Equatable {
        public let description: String
    }

    public static func read(_ path: String) -> Result<Data, Problem> {
        let expanded = path.hasPrefix("~/") ? NSHomeDirectory() + path.dropFirst() : path
        guard let file = FileHandle(forReadingAtPath: expanded) else { return .failure(Problem(description: "cannot read the icon \(path)")) }
        defer { file.closeFile() }
        let data = file.readData(ofLength: largestSize + 1)
        guard data.count <= largestSize else {
            return .failure(Problem(description: "the icon \(path) is too large: \(largestSize / 1024) KB at most"))
        }
        let isPNG = data.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let isJPEG = data.starts(with: [0xFF, 0xD8, 0xFF])
        guard isPNG || isJPEG else { return .failure(Problem(description: "the icon \(path) is neither a PNG nor a JPEG picture")) }
        return .success(data)
    }
}
