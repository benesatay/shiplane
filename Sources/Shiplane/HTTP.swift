import Foundation

enum HTTP {
    /// Returns the body of a 2xx response, nil otherwise.
    /// Callers already run off the main actor, so a blocking wait keeps every transport synchronous.
    static func send(_ request: URLRequest) -> Data? {
        var request = request
        request.timeoutInterval = 20
        let semaphore = DispatchSemaphore(value: 0)
        var body: Data?
        URLSession.shared.dataTask(with: request) { data, response, _ in
            if let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) { body = data }
            semaphore.signal()
        }.resume()
        semaphore.wait()
        return body
    }
}
