import CryptoKit
import Foundation

enum DeliveryReceipt: Equatable {
    case unknown, matches, different, pending

    private struct Receipt: Decodable {
        let sha256: String
    }

    static func check(executable: URL, roots: [URL]) -> Self {
        let directories = roots.map { $0.appendingPathComponent(".git") }
        if directories.contains(where: { FileManager.default.fileExists(atPath: $0.appendingPathComponent("delivery-pending").path) }) {
            return .pending
        }
        let receipts = directories.map { $0.appendingPathComponent("delivery-installed.json") }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        guard receipts.count == 1, let file = receipts.first, let data = try? Data(contentsOf: file),
              let receipt = try? JSONDecoder().decode(Receipt.self, from: data),
              receipt.sha256.count == 64, receipt.sha256.allSatisfy(\.isHexDigit),
              let bytes = try? Data(contentsOf: executable, options: .mappedIfSafe) else { return .unknown }
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        return digest == receipt.sha256.lowercased() ? .matches : .different
    }
}
