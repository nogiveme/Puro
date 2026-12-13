import Foundation

/// 最小但健壮的 CSV 编解码：支持引号、转义引号、字段内逗号/换行、CRLF 与 UTF-8 BOM。
enum CSVCodec {

    static func escape(_ field: String) -> String {
        let needsQuoting = field.contains(",")
            || field.contains("\"")
            || field.contains("\n")
            || field.contains("\r")
        guard needsQuoting else { return field }
        let escaped = field.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }

    static func parse(text: String) -> [[String]] {
        // 按 Unicode 标量而不是 Character 迭代：Swift 会把 CRLF 当成单个字素。
        var scalars = Array(text.unicodeScalars)
        if scalars.first == "\u{FEFF}" {
            scalars.removeFirst()
        }
        guard !scalars.isEmpty else { return [] }

        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var index = 0

        while index < scalars.count {
            let scalar = scalars[index]
            if inQuotes {
                if scalar == "\"" {
                    if index + 1 < scalars.count, scalars[index + 1] == "\"" {
                        field.unicodeScalars.append("\"")
                        index += 2
                    } else {
                        inQuotes = false
                        index += 1
                    }
                } else {
                    field.unicodeScalars.append(scalar)
                    index += 1
                }
            } else {
                switch scalar {
                case "\"":
                    inQuotes = true
                    index += 1
                case ",":
                    row.append(field)
                    field = ""
                    index += 1
                case "\r":
                    row.append(field)
                    field = ""
                    rows.append(row)
                    row = []
                    if index + 1 < scalars.count, scalars[index + 1] == "\n" {
                        index += 2
                    } else {
                        index += 1
                    }
                case "\n":
                    row.append(field)
                    field = ""
                    rows.append(row)
                    row = []
                    index += 1
                default:
                    field.unicodeScalars.append(scalar)
                    index += 1
                }
            }
        }

        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }

        // 丢弃纯空行（例如文件末尾的换行）。
        return rows.filter { row in
            !(row.count == 1 && row[0].trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }
}
