import Common

/// Writes the new value of a runtime-changeable setting back to the TOML config file.
///
/// The function deliberately preserves the rest of the file, including comments and formatting.
/// Only the value on the matching line is replaced. If the key is not present in the file, it's
/// inserted into the appropriate table, a new table is created, or it's added at the root level.
@MainActor func persistRuntimeConfigValue(keyPath: String, value: RuntimeConfigValue) -> ResOrStr<Void> {
    let url = configUrl
    if url.standardizedFileURL == defaultConfigUrl.standardizedFileURL {
        return .failure(
            "No custom config file found. Copy the default config to ~/.aerospace.toml before using --persist",
        )
    }
    let text: String
    do {
        text = try String(contentsOf: url, encoding: .utf8)
    } catch {
        return .failure("Can't read config file \(url.path.singleQuoted): \(error.localizedDescription)")
    }
    let newText = applyTomlValueChange(
        text,
        keyPath: keyPath.split(separator: ".").map(String.init),
        value: value,
    )
    do {
        try newText.write(to: url, atomically: true, encoding: .utf8)
        return .success(())
    } catch {
        return .failure("Can't write config file \(url.path.singleQuoted): \(error.localizedDescription)")
    }
}

func applyTomlValueChange(_ text: String, keyPath: [String], value: RuntimeConfigValue) -> String {
    check(!keyPath.isEmpty)
    let literal = value.tomlLiteral
    var lines = text.components(separatedBy: "\n")

    var currentSection: [String]? = []
    var sections: [TomlSection] = []
    var firstHeaderIndex: Int? = nil

    for (index, line) in lines.enumerated() {
        if let header = parseTomlTableHeader(line) {
            if firstHeaderIndex == nil { firstHeaderIndex = index }
            if sections.indices.last != nil { sections[sections.count - 1].endIndex = index }
            sections.append(TomlSection(path: header.isArrayTable ? nil : header.path, headerIndex: index, endIndex: lines.count))
            currentSection = header.isArrayTable ? nil : header.path
            continue
        }
        guard let section = currentSection,
              let assignment = parseTomlAssignment(line, section: section),
              assignment.key == keyPath
        else { continue }
        let valueEnd = findTomlValueEnd(lines: lines, startLine: index, valueStart: assignment.valueStart)
        var tailStart = valueEnd.valueEnd
        while tailStart > valueEnd.line.startIndex {
            let previous = valueEnd.line.index(before: tailStart)
            if valueEnd.line[previous] == " " || valueEnd.line[previous] == "\t" {
                tailStart = previous
            } else {
                break
            }
        }
        var valueBegin = assignment.valueStart
        while valueBegin < lines[index].endIndex,
              lines[index][valueBegin] == " " || lines[index][valueBegin] == "\t"
        {
            valueBegin = lines[index].index(after: valueBegin)
        }
        let spacing: String = valueBegin > assignment.valueStart
            ? String(lines[index][assignment.valueStart..<valueBegin])
            : " "
        let newLine = lines[index][..<assignment.valueStart] + spacing + literal + valueEnd.line[tailStart...]
        lines.replaceSubrange(index ... valueEnd.endLine, with: [newLine])
        return lines.joined(separator: "\n")
    }

    let parent = Array(keyPath.dropLast())
    let lastComponent = keyPath.last.orDie()
    let insertion: (index: Int, line: String)
    if parent.isEmpty {
        insertion = (firstHeaderIndex ?? indexAtEndOfFile(lines), "\(lastComponent) = \(literal)")
    } else if let section = sections.last(where: { $0.path == parent }) {
        insertion = (
            endOfSectionContent(section, lines: lines),
            "\(indentation(ofSection: section, lines: lines))\(lastComponent) = \(literal)",
        )
    } else if let section = sections
        .filter({ $0.path.map { parent.starts(with: $0) } == true })
        .max(by: { $0.path.orDie().count < $1.path.orDie().count })
    {
        let prefix = section.path.orDie()
        let relativeKey = (Array(parent.dropFirst(prefix.count)) + [lastComponent]).joined(separator: ".")
        insertion = (
            endOfSectionContent(section, lines: lines),
            "\(indentation(ofSection: section, lines: lines))\(relativeKey) = \(literal)",
        )
    } else {
        let newSection = parent.joined(separator: ".")
        let index = indexAtEndOfFile(lines)
        insertion = (index, "\n[\(newSection)]\n\(lastComponent) = \(literal)")
    }
    lines.insert(insertion.line, at: insertion.index)
    return lines.joined(separator: "\n")
}

private struct TomlSection {
    let path: [String]?
    let headerIndex: Int
    var endIndex: Int
}

private struct TomlAssignment {
    let key: [String]
    /// Index right after the `=` sign.
    let valueStart: String.Index
}

private func parseTomlTableHeader(_ line: String) -> (path: [String], isArrayTable: Bool)? {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    let isArrayTable = trimmed.hasPrefix("[[")
    guard trimmed.hasPrefix("[") else { return nil }
    let openingCount = isArrayTable ? 2 : 1
    let closing = isArrayTable ? "]]" : "]"
    guard let closeRange = trimmed.range(of: closing, range: trimmed.index(trimmed.startIndex, offsetBy: openingCount)..<trimmed.endIndex) else { return nil }
    let inner = trimmed[trimmed.index(trimmed.startIndex, offsetBy: openingCount)..<closeRange.lowerBound]
    let path = inner.split(separator: ".").map { normalizeTomlKey(String($0)) }
    guard !path.isEmpty else { return nil }
    return (path, isArrayTable)
}

private func normalizeTomlKey(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespaces)
    if trimmed.count >= 2,
       (trimmed.first == "\"" && trimmed.last == "\"") || (trimmed.first == "'" && trimmed.last == "'")
    {
        return String(trimmed.dropFirst().dropLast())
    }
    return trimmed
}

private func parseTomlAssignment(_ line: String, section: [String]) -> TomlAssignment? {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    guard !trimmed.isEmpty, !trimmed.hasPrefix("#"), !trimmed.hasPrefix("[") else { return nil }
    guard let equalsIndex = line.firstIndex(of: "=") else { return nil }
    let rawKey = String(line[..<equalsIndex]).trimmingCharacters(in: .whitespaces)
    guard !rawKey.isEmpty else { return nil }
    let key = rawKey.split(separator: ".").map { normalizeTomlKey(String($0)) }
    guard !key.isEmpty else { return nil }
    return TomlAssignment(key: section + key, valueStart: line.index(after: equalsIndex))
}

private func findTomlValueEnd(
    lines: [String],
    startLine: Int,
    valueStart: String.Index,
) -> (line: String, valueEnd: String.Index, endLine: Int) {
    var depth = 0
    var inBasicString = false
    var inLiteralString = false
    var isEscaped = false
    var lineIndex = startLine
    while lineIndex < lines.count {
        let line = lines[lineIndex]
        var index = lineIndex == startLine ? valueStart : line.startIndex
        charLoop: while index < line.endIndex {
            let char = line[index]
            if isEscaped {
                isEscaped = false
            } else if inBasicString {
                if char == "\\" {
                    isEscaped = true
                } else if char == "\"" {
                    inBasicString = false
                }
            } else if inLiteralString {
                if char == "'" {
                    inLiteralString = false
                }
            } else {
                switch char {
                    case "[", "{": depth += 1
                    case "]", "}": depth = max(0, depth - 1)
                    case "\"": inBasicString = true
                    case "'": inLiteralString = true
                    case "#":
                        if depth == 0 { return (line, index, lineIndex) }
                        break charLoop // The rest of the line is a comment
                    default: break
                }
            }
            index = line.index(after: index)
        }
        if depth == 0 && !inBasicString && !inLiteralString {
            return (line, line.endIndex, lineIndex)
        }
        lineIndex += 1
    }
    let lastIndex = max(0, lines.count - 1)
    return (lines[lastIndex], lines[lastIndex].endIndex, lastIndex)
}

private func indexAtEndOfFile(_ lines: [String]) -> Int {
    lines.last == "" ? lines.count - 1 : lines.count
}

private func endOfSectionContent(_ section: TomlSection, lines: [String]) -> Int {
    var index = section.endIndex
    while index > section.headerIndex + 1, lines[index - 1].trimmingCharacters(in: .whitespaces).isEmpty {
        index -= 1
    }
    return index
}

private func indentation(ofSection section: TomlSection, lines: [String]) -> String {
    var index = section.endIndex - 1
    while index > section.headerIndex {
        let line = lines[index]
        if !line.trimmingCharacters(in: .whitespaces).isEmpty {
            return String(line.prefix(while: { $0 == " " || $0 == "\t" }))
        }
        index -= 1
    }
    return String(lines[section.headerIndex].prefix(while: { $0 == " " || $0 == "\t" })) + "    "
}

extension RuntimeConfigValue {
    var tomlLiteral: String {
        switch self {
            case .int(let value): value.description
            case .bool(let value): value.description
            case .string(let value): value.tomlQuoted
            case .stringArray(let value): "[" + value.map(\.tomlQuoted).joined(separator: ", ") + "]"
        }
    }
}

extension String {
    /// A TOML basic string.
    fileprivate var tomlQuoted: String {
        "\"\(replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\""
    }
}
