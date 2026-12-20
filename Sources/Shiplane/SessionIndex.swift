import Foundation

struct EditorSession: Equatable {
    let tool: String
    let id: String
    let date: Date
    let log: URL

    var label: String { "\(tool) · \(id.suffix(8))" }
}

struct LocalChange: Equatable {
    let file: String
    var editors: [EditorSession] = []

    var attribution: String {
        let names = editors.map(\.label).joined(separator: ", ")
        switch editors.count {
        case 0: return "Oturum bilinmiyor"
        case 1: return names
        default: return "Birden çok oturum · \(names)"
        }
    }
}

struct SessionIndex {
    let home: URL

    func sessions(at root: URL) -> [EditorSession] {
        let folder = root.path.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ".", with: "-")
        let directory = home.appendingPathComponent(".claude/projects/\(folder)")
        let logs = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        var result = logs.compactMap { log -> EditorSession? in
            guard log.pathExtension == "jsonl",
                  let date = try? log.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return nil }
            return EditorSession(tool: "Claude", id: log.deletingPathExtension().lastPathComponent, date: date, log: log)
        }
        let database = home.appendingPathComponent(".codex/state_5.sqlite")
        if FileManager.default.fileExists(atPath: database.path) {
            let cwd = root.path.replacingOccurrences(of: "'", with: "''")
            let query = "SELECT id,updated_at,rollout_path FROM threads WHERE cwd='\(cwd)' AND archived=0 ORDER BY updated_at DESC LIMIT 40"
            if let json = Shell.run("/usr/bin/sqlite3", ["-readonly", "-json", database.path, query]),
               let rows = try? JSONDecoder().decode([ThreadRow].self, from: Data(json.utf8)) {
                result += rows.map {
                    EditorSession(tool: "Codex", id: $0.id, date: Date(timeIntervalSince1970: $0.updated_at),
                                  log: URL(fileURLWithPath: $0.rollout_path))
                }
            }
        }
        return result.sorted { $0.date > $1.date }
    }

    private struct ThreadRow: Decodable {
        let id: String
        let updated_at: TimeInterval
        let rollout_path: String
    }

    func changes(status: String, root: URL, sessions: [EditorSession], since: Date) -> [LocalChange] {
        var fields = status.split(separator: "\0").makeIterator()
        var changes: [LocalChange] = []
        while let field = fields.next() {
            guard field.count > 3 else { continue }
            changes.append(LocalChange(file: String(field.dropFirst(3))))
            if field.prefix(2).contains(where: { $0 == "R" || $0 == "C" }) { _ = fields.next() }
        }
        guard !changes.isEmpty else { return [] }
        for session in sessions where session.date >= since {
            let edits = editedFiles(session, root: root, since: since)
            for index in changes.indices where edits.contains(root.appendingPathComponent(changes[index].file).path) {
                changes[index].editors.append(session)
            }
        }
        return changes
    }

    private func editedFiles(_ session: EditorSession, root: URL, since: Date) -> Set<String> {
        let base = home.appendingPathComponent(session.tool == "Codex" ? ".codex/sessions" : ".claude/projects")
        guard session.log.resolvingSymlinksInPath().path.hasPrefix(base.resolvingSymlinksInPath().path + "/"),
              let handle = try? FileHandle(forReadingFrom: session.log) else { return [] }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd() else { return [] }
        let limit: UInt64 = 2_000_000
        do { try handle.seek(toOffset: end > limit ? end - limit : 0) } catch { return [] }
        guard let data = try? handle.read(upToCount: Int(limit)) else { return [] }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var files = Set<String>()
        let key = Data((session.tool == "Codex" ? "\"patch_apply_end\"" : "\"toolUseResult\"").utf8)
        guard data.range(of: key) != nil else { return [] }
        for line in data.split(separator: 10) {
            guard line.range(of: key) != nil,
                  let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let timestamp = row["timestamp"] as? String, let date = formatter.date(from: timestamp), date > since else { continue }
            if session.tool == "Codex", row["type"] as? String == "event_msg",
               let event = row["payload"] as? [String: Any], event["type"] as? String == "patch_apply_end",
               event["success"] as? Bool == true, let changes = event["changes"] as? [String: Any] {
                files.formUnion(changes.keys.filter { $0.hasPrefix("/") })
            } else if session.tool == "Claude", row["cwd"] as? String == root.path,
                      let result = row["toolUseResult"] as? [String: Any],
                      (result["structuredPatch"] as? [Any])?.isEmpty == false || result["type"] as? String == "create",
                      let path = result["filePath"] as? String {
                files.insert(path)
            }
        }
        return files
    }
}
