// The text of a thread read from a file: a command is one line, a post often is not.

import Foundation

public enum PostFile {
    /// Far more than a post anybody reads, far less than what a mistaken path could hold.
    public static let largestSize = 64 * 1024

    public struct Problem: Error, Equatable {
        public let description: String
    }

    public static func read(_ path: String) -> Result<String, Problem> {
        let expanded = path.hasPrefix("~/") ? NSHomeDirectory() + path.dropFirst() : path
        guard let file = FileHandle(forReadingAtPath: expanded) else { return .failure(Problem(description: "Cannot read \(path).")) }
        defer { file.closeFile() }
        let data = file.readData(ofLength: largestSize + 1)
        guard data.count <= largestSize else {
            return .failure(Problem(description: "\(path) is too large for a post: \(largestSize / 1024) KB at most."))
        }
        guard let text = String(data: data, encoding: .utf8) else {
            return .failure(Problem(description: "\(path) is not a text file (UTF-8)."))
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(Problem(description: "\(path) is empty.")) }
        return .success(trimmed)
    }
}
