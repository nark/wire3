// Small formatting helpers shared by the views.

public enum Format {
    /// A byte count in the largest unit that keeps it readable (`1.5 MB`). A KB is 1000 bytes, as in the
    /// limits of a server and in the other clients.
    public static func bytes(_ count: UInt64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        var value = Double(count)
        var unit = 0
        while value >= 1000, unit < units.count - 1 {
            value /= 1000
            unit += 1
        }
        if unit == 0 { return "\(count) B" }
        let tenths = (value * 10).rounded() / 10
        if tenths >= 100 || tenths == tenths.rounded() { return "\(Int(tenths.rounded())) \(units[unit])" }
        let whole = Int(tenths)
        let fraction = Int((tenths - Double(whole)) * 10 + 0.5)
        return "\(whole).\(fraction) \(units[unit])"
    }

    /// Progress of a transfer as an ASCII bar: `[#####.....]  50%`.
    public static func progressBar(done: UInt64, total: UInt64, width: Int = 20) -> String {
        let width = max(4, width)
        let fraction = total == 0 ? 1.0 : min(1.0, Double(done) / Double(total))
        let filled = Int((fraction * Double(width)).rounded(.down))
        let percent = Int((fraction * 100).rounded(.down))
        let bar = String(repeating: "#", count: filled) + String(repeating: ".", count: width - filled)
        return "[\(bar)] " + TextWidth.padLeft("\(percent)%", to: 4)
    }

    /// A duration in seconds as `1d 2h`, `3h 4m`, `5m 6s` or `7s`.
    public static func duration(_ seconds: Double) -> String {
        let total = Int(max(0, seconds))
        let days = total / 86400
        let hours = (total % 86400) / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        if minutes > 0 { return "\(minutes)m \(secs)s" }
        return "\(secs)s"
    }

    /// Joins a folder path of the server and a name, or resolves `..` and `.`.
    public static func remotePath(_ path: String, relativeTo base: String) -> String {
        var parts: [Substring] = path.hasPrefix("/") ? [] : base.split(separator: "/")
        for part in path.split(separator: "/") {
            if part == "." { continue }
            if part == ".." {
                if !parts.isEmpty { parts.removeLast() }
            } else {
                parts.append(part)
            }
        }
        return "/" + parts.joined(separator: "/")
    }

    /// The last component of a path of the server.
    public static func lastComponent(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? "/"
    }
}
