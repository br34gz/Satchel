import Foundation

// file_search and file_list: searching and listing done by the app itself.
//
// The Linux system is emulated, and a recursive grep or find in it is many
// times slower than on a real machine (a search of the Python library that
// takes under a second on a laptop took 96 seconds here). The files those
// commands read are ordinary files in the app's storage, so the app can read
// them directly at the phone's full speed. These two tools do that.

enum SatchelFileSearch {
    struct SearchRequest: Sendable {
        let root: URL
        let linuxPath: String
        let pattern: String
        let regex: Bool
        let ignoreCase: Bool
        let glob: String?
        let context: Int
        let maxResults: Int
        let filesOnly: Bool
        let hidden: Bool
    }

    struct ListRequest: Sendable {
        let root: URL
        let linuxPath: String
        let glob: String?
        let recursive: Bool
        let depth: Int
        let maxResults: Int
        let hidden: Bool
    }

    struct Output: Sendable {
        let text: String
        let ok: Bool
    }

    /// Folders that are never worth walking into: other people's code and caches.
    static let skippedFolders: Set<String> = [
        ".git", "node_modules", "__pycache__", ".venv", "venv", ".mypy_cache", ".pytest_cache", ".cache",
    ]

    /// Files larger than this are passed over: a source file is never this big.
    static let largestFile = 2_000_000
    /// A search gives up after this long and says so.
    static let timeLimit: TimeInterval = 20
    /// The most text one result may hold.
    static let outputLimit = 30_000

    /// What the chat shows for a search while it runs.
    static func title(search pattern: String, path: String?) -> String {
        let place = (path?.isEmpty == false) ? " in " + (path ?? "") : ""
        return "search \"" + pattern + "\"" + place
    }

    // MARK: Search

    static func search(_ request: SearchRequest) -> Output {
        let started = Date()
        let source = request.regex ? request.pattern : NSRegularExpression.escapedPattern(for: request.pattern)
        var options: NSRegularExpression.Options = [.anchorsMatchLines]
        if request.ignoreCase { options.insert(.caseInsensitive) }
        guard let expression = try? NSRegularExpression(pattern: source, options: options) else {
            return Output(text: "Error: '\(request.pattern)' is not a valid regular expression. Leave out regex (or pass false) to search for it as plain text.",
                          ok: false)
        }

        var lines: [String] = []
        var size = 0
        var matches = 0
        var filesWithMatches = 0
        var searched = 0
        var tooBig = 0
        var notDownloaded = 0
        var stopped: String?

        func scan(hostPath: String, shown: String) {
            guard let data = FileManager.default.contents(atPath: hostPath), !data.isEmpty else { return }
            if data.prefix(512).contains(0) { return }
            searched += 1
            let string = String(decoding: data, as: UTF8.self)
            let text = string as NSString
            let whole = NSRange(location: 0, length: text.length)

            if request.filesOnly {
                let count = expression.numberOfMatches(in: string, options: [], range: whole)
                guard count > 0 else { return }
                filesWithMatches += 1
                matches += count
                let line = shown + ": " + String(count)
                lines.append(line)
                size += line.count + 1
                if filesWithMatches >= request.maxResults || size > outputLimit { stopped = "limit" }
                return
            }

            var starts: [Int] = []
            var lastMatchLine = -1
            var lastShownLine = -1
            var hit = false
            expression.enumerateMatches(in: string, options: [], range: whole) { result, _, stop in
                guard let result else { return }
                if starts.isEmpty { starts = lineStarts(text) }
                let index = lineIndex(starts, result.range.location)
                if index == lastMatchLine { return }
                lastMatchLine = index
                if !hit {
                    hit = true
                    filesWithMatches += 1
                }
                matches += 1
                let low = max(0, index - request.context)
                let high = min(starts.count - 1, index + request.context)
                for number in low...high {
                    if number != index && number <= lastShownLine { continue }
                    let body = lineText(text, starts, number)
                    let line = number == index
                        ? shown + ":" + String(number + 1) + ": " + body
                        : shown + "-" + String(number + 1) + "- " + body
                    lines.append(line)
                    size += line.count + 1
                    lastShownLine = max(lastShownLine, number)
                }
                if matches >= request.maxResults || size > outputLimit {
                    stopped = "limit"
                    stop.pointee = true
                }
            }
        }

        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: request.root.path, isDirectory: &isFolder) else {
            return Output(text: "Error: No such file or folder: \(request.linuxPath)", ok: false)
        }

        if !isFolder.boolValue {
            scan(hostPath: request.root.path, shown: request.linuxPath)
        } else if let walker = FileManager.default.enumerator(atPath: request.root.path) {
            while let relative = walker.nextObject() as? String {
                if stopped != nil { break }
                if Date().timeIntervalSince(started) > timeLimit {
                    stopped = "time"
                    break
                }
                let name = (relative as NSString).lastPathComponent
                let kind = walker.fileAttributes?[.type] as? FileAttributeType
                if kind == .typeDirectory {
                    if skippedFolders.contains(name) || (!request.hidden && name.hasPrefix(".")) {
                        walker.skipDescendants()
                    }
                    continue
                }
                guard kind == .typeRegular else { continue }
                if !request.hidden && name.hasPrefix(".") { continue }
                if let glob = request.glob, fnmatch(glob, name, 0) != 0, fnmatch(glob, relative, 0) != 0 { continue }
                let bytes = (walker.fileAttributes?[.size] as? NSNumber)?.intValue ?? 0
                if bytes > largestFile {
                    tooBig += 1
                    continue
                }
                let hostPath = request.root.path + "/" + relative
                if !isDownloaded(hostPath) {
                    notDownloaded += 1
                    continue
                }
                scan(hostPath: hostPath, shown: join(request.linuxPath, relative))
            }
        } else {
            return Output(text: "Error: Could not read the folder \(request.linuxPath)", ok: false)
        }

        let took = String(format: "%.2f", Date().timeIntervalSince(started))
        var header = request.filesOnly
            ? "[file_search | \(filesWithMatches) files with matches (\(matches) matches) | \(searched) files searched | \(took)s]"
            : "[file_search | \(matches) matching lines in \(filesWithMatches) files | \(searched) files searched | \(took)s]"
        if stopped == "limit" {
            header += "\nStopped at the result limit, so there are more matches than shown. Narrow the pattern, path or glob, or use files_only."
        } else if stopped == "time" {
            header += "\nStopped after \(Int(timeLimit)) seconds, so the search is incomplete. Search a smaller folder."
        }
        if tooBig > 0 { header += "\n\(tooBig) files over 2 MB were not searched." }
        if notDownloaded > 0 { header += "\n\(notDownloaded) files are in iCloud and not downloaded, so they were not searched." }
        if lines.isEmpty { return Output(text: header + "\nNo matches.", ok: true) }
        return Output(text: header + "\n" + lines.joined(separator: "\n"), ok: true)
    }

    /// Where each line of the text begins, as UTF-16 offsets.
    private static func lineStarts(_ text: NSString) -> [Int] {
        var starts = [0]
        let length = text.length
        var from = 0
        while from < length {
            let found = text.range(of: "\n", options: [], range: NSRange(location: from, length: length - from))
            if found.location == NSNotFound { break }
            from = found.location + 1
            starts.append(from)
        }
        return starts
    }

    /// The line an offset falls in: the last line that starts at or before it.
    private static func lineIndex(_ starts: [Int], _ offset: Int) -> Int {
        var low = 0
        var high = starts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if starts[middle] <= offset {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return low
    }

    private static func lineText(_ text: NSString, _ starts: [Int], _ number: Int) -> String {
        let from = starts[number]
        var to = number + 1 < starts.count ? starts[number + 1] - 1 : text.length
        if to < from { to = from }
        var line = text.substring(with: NSRange(location: from, length: to - from))
        if line.hasSuffix("\r") { line.removeLast() }
        if line.count > 300 { line = String(line.prefix(300)) + " …" }
        return line
    }

    /// A file kept in iCloud may be only a name until it is opened, and
    /// opening it would wait on a download. Those are passed over.
    private static func isDownloaded(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        guard let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
              values.isUbiquitousItem == true else { return true }
        return values.ubiquitousItemDownloadingStatus == .current
    }

    private static func join(_ folder: String, _ relative: String) -> String {
        folder.hasSuffix("/") ? folder + relative : folder + "/" + relative
    }

    // MARK: List

    static func list(_ request: ListRequest) -> Output {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: request.root.path, isDirectory: &isFolder) else {
            return Output(text: "Error: No such file or folder: \(request.linuxPath)", ok: false)
        }
        guard isFolder.boolValue else {
            let bytes = ((try? FileManager.default.attributesOfItem(atPath: request.root.path))?[.size] as? NSNumber)?.intValue ?? 0
            return Output(text: "[file_list | \(request.linuxPath) is a file, \(sizeText(bytes))]", ok: true)
        }
        guard let walker = FileManager.default.enumerator(atPath: request.root.path) else {
            return Output(text: "Error: Could not read the folder \(request.linuxPath)", ok: false)
        }

        var entries: [String] = []
        var folders = 0
        var files = 0
        var more = false
        let deepest = request.recursive ? max(1, request.depth) : 1
        while let relative = walker.nextObject() as? String {
            let name = (relative as NSString).lastPathComponent
            let kind = walker.fileAttributes?[.type] as? FileAttributeType
            let isDirectory = kind == .typeDirectory
            let hiddenAway = !request.hidden && name.hasPrefix(".")
            if isDirectory {
                let skip = skippedFolders.contains(name)
                if hiddenAway || skip || walker.level >= deepest { walker.skipDescendants() }
                if hiddenAway { continue }
                if let glob = request.glob, fnmatch(glob, name, 0) != 0 { continue }
                folders += 1
                entries.append(relative + "/" + (skip && request.recursive ? "  (not listed inside)" : ""))
            } else {
                if hiddenAway { continue }
                if let glob = request.glob, fnmatch(glob, name, 0) != 0, fnmatch(glob, relative, 0) != 0 { continue }
                files += 1
                let bytes = (walker.fileAttributes?[.size] as? NSNumber)?.intValue ?? 0
                entries.append(relative + "  " + sizeText(bytes))
            }
            if entries.count >= request.maxResults {
                more = true
                break
            }
        }
        entries.sort()
        var header = "[file_list | \(request.linuxPath) | \(folders) folders, \(files) files"
        header += request.recursive ? " | to depth \(deepest)]" : "]"
        if more { header += "\nStopped at \(request.maxResults) entries, so there are more. List a smaller folder or pass a glob." }
        if entries.isEmpty { return Output(text: header + "\nNothing here.", ok: true) }
        return Output(text: header + "\n" + entries.joined(separator: "\n"), ok: true)
    }

    private static func sizeText(_ bytes: Int) -> String {
        if bytes < 1024 { return String(bytes) + " B" }
        if bytes < 1_048_576 { return String(format: "%.1f KB", Double(bytes) / 1024) }
        return String(format: "%.1f MB", Double(bytes) / 1_048_576)
    }
}

// MARK: - The tools

extension AIChatViewModel {
    private static func satchelArguments(_ json: String) -> [String: Any] {
        guard let data = json.data(using: .utf8),
              let dictionary = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return dictionary
    }

    private static func satchelFlag(_ value: Any?) -> Bool {
        if let flag = value as? Bool { return flag }
        if let text = value as? String { return text.lowercased() == "true" }
        return false
    }

    func executeFileSearch(from json: String) async -> FileToolResult {
        let arguments = Self.satchelArguments(json)
        guard let pattern = arguments["pattern"] as? String, !pattern.isEmpty else {
            return FileToolResult(output: "Error: Missing required 'pattern' parameter", success: false)
        }
        guard let path = arguments["path"] as? String, !path.isEmpty else {
            return FileToolResult(output: "Error: Missing required 'path' parameter", success: false)
        }
        guard let root = await resolvePathForDirectRead(path) else {
            return FileToolResult(output: "Error: Invalid path: \(path)", success: false)
        }
        let glob = (arguments["glob"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let request = SatchelFileSearch.SearchRequest(
            root: root,
            linuxPath: path,
            pattern: pattern,
            regex: Self.satchelFlag(arguments["regex"]),
            ignoreCase: Self.satchelFlag(arguments["ignore_case"]),
            glob: glob,
            context: min(max((arguments["context"] as? Int) ?? 0, 0), 5),
            maxResults: min(max((arguments["max_results"] as? Int) ?? 100, 1), 500),
            filesOnly: Self.satchelFlag(arguments["files_only"]),
            hidden: Self.satchelFlag(arguments["include_hidden"]))
        let output = await Task.detached(priority: .userInitiated) {
            SatchelFileSearch.search(request)
        }.value
        return FileToolResult(output: output.text, success: output.ok)
    }

    func executeFileList(from json: String) async -> FileToolResult {
        let arguments = Self.satchelArguments(json)
        guard let path = arguments["path"] as? String, !path.isEmpty else {
            return FileToolResult(output: "Error: Missing required 'path' parameter", success: false)
        }
        guard let root = await resolvePathForDirectRead(path) else {
            return FileToolResult(output: "Error: Invalid path: \(path)", success: false)
        }
        let glob = (arguments["glob"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let request = SatchelFileSearch.ListRequest(
            root: root,
            linuxPath: path,
            glob: glob,
            recursive: Self.satchelFlag(arguments["recursive"]),
            depth: min(max((arguments["depth"] as? Int) ?? 3, 1), 8),
            maxResults: min(max((arguments["max_results"] as? Int) ?? 300, 1), 2000),
            hidden: Self.satchelFlag(arguments["include_hidden"]))
        let output = await Task.detached(priority: .userInitiated) {
            SatchelFileSearch.list(request)
        }.value
        return FileToolResult(output: output.text, success: output.ok)
    }
}
