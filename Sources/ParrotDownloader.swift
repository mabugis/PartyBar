import Foundation

/// Downloads the party parrots from cultofthepartyparrot.com, the same set as
/// fetch-parrots.sh: every GIF under /parrots/ and /other-parrots/ (HD where available), plus
/// the Bosnian flag parrot. Parrots that are already there are skipped.
enum ParrotDownloader {
    static let site = URL(string: "https://cultofthepartyparrot.com")!
    private static let extras = ["/flags/hd/bosniaandherzegovinaparrot.gif"]
    private static let userAgent = "PartyBar/1.0"

    struct Result {
        var added = 0
        var failed = 0
        var total = 0
    }

    /// Downloads the parrots missing from `folder`, four at a time.
    static func download(into folder: URL,
                         progress: @escaping @Sendable (_ done: Int, _ total: Int) -> Void = { _, _ in }) async throws -> Result {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let todo = try await parrotPaths().filter {
            !FileManager.default.fileExists(atPath: folder.appendingPathComponent(fileName($0)).path)
        }
        var result = Result(total: todo.count)
        progress(0, todo.count)
        for start in stride(from: 0, to: todo.count, by: 4) {
            let batch = todo[start..<min(start + 4, todo.count)]
            let succeeded = await withTaskGroup(of: Bool.self) { group -> Int in
                for path in batch { group.addTask { await fetch(path, into: folder) } }
                var count = 0
                for await ok in group where ok { count += 1 }
                return count
            }
            result.added += succeeded
            result.failed += batch.count - succeeded
            progress(start + batch.count, todo.count)
        }
        return result
    }

    /// Every parrot on the site, the HD copy preferred, one per file name.
    static func parrotPaths() async throws -> [String] {
        var request = URLRequest(url: site, timeoutInterval: 30)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }

        let html = String(decoding: data, as: UTF8.self)
        let regex = try NSRegularExpression(pattern: #""(/(?:parrots|other-parrots)/[^"]+\.gif)""#)
        let found = regex.matches(in: html, range: NSRange(html.startIndex..., in: html)).compactMap {
            Range($0.range(at: 1), in: html).map { String(html[$0]) }
        }
        let all = Set(found).sorted() + extras
        let hdFirst = all.filter { $0.contains("/hd/") } + all.filter { !$0.contains("/hd/") }
        var seen = Set<String>()
        return hdFirst.filter { path in
            let name = fileName(path)
            guard isSafe(name), !seen.contains(name) else { return false }
            seen.insert(name)
            return true
        }
    }

    private static func fileName(_ path: String) -> String {
        (path as NSString).lastPathComponent
    }

    /// Plain file names only, so nothing from the page can write outside the folder.
    private static func isSafe(_ name: String) -> Bool {
        name.range(of: #"^[A-Za-z0-9_.-]+\.gif$"#, options: .regularExpression) != nil
    }

    private static func fetch(_ path: String, into folder: URL) async -> Bool {
        guard let url = URL(string: path, relativeTo: site) else { return false }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              data.starts(with: Array("GIF8".utf8))     // only keep real GIFs
        else { return false }
        return (try? data.write(to: folder.appendingPathComponent(fileName(path)), options: .atomic)) != nil
    }
}
