import Foundation

/// Renders the user's file-name template into a concrete file name.
/// Tokens are strftime-style: %Y 4-digit year, %y 2-digit year, %m month,
/// %d day, %H hour, %M minute, %S second, %% literal percent. Unknown
/// tokens pass through untouched so a typo degrades visibly, not silently.
public enum FilenameTemplateRenderer {
    public static func render(
        _ template: String,
        date: Date,
        calendar: Calendar = .current
    ) -> String {
        let c = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: date
        )
        func pad(_ value: Int?, width: Int = 2) -> String {
            String(format: "%0\(width)d", value ?? 0)
        }

        var out = ""
        var i = template.startIndex
        while i < template.endIndex {
            let ch = template[i]
            let next = template.index(after: i)
            guard ch == "%", next < template.endIndex else {
                out.append(ch)
                i = next
                continue
            }
            switch template[next] {
            case "Y": out += pad(c.year, width: 4)
            case "y": out += pad((c.year ?? 0) % 100)
            case "m": out += pad(c.month)
            case "d": out += pad(c.day)
            case "H": out += pad(c.hour)
            case "M": out += pad(c.minute)
            case "S": out += pad(c.second)
            case "%": out += "%"
            default:
                out.append(ch)
                out.append(template[next])
            }
            i = template.index(after: next)
        }
        return sanitized(out)
    }

    /// "/" is a path separator; a template must never escape its directory.
    private static func sanitized(_ name: String) -> String {
        name.replacingOccurrences(of: "/", with: "-")
    }
}
