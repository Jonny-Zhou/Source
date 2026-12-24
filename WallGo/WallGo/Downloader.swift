// WallGo（壁纸走起）— 原图下载：进度回调 + 可取消（原图可能十几 MB）。
import Foundation

final class Downloader: NSObject, URLSessionDownloadDelegate {
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var continuation: CheckedContinuation<URL, Error>?
    private var onProgress: ((Double) -> Void)?
    private var destination: URL?

    func download(from urlString: String, fileExtension: String,
                  onProgress: @escaping (Double) -> Void) async throws -> URL {
        guard let url = URL(string: urlString) else { throw APIError.dataError }
        self.onProgress = onProgress
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("wallgo-\(UUID().uuidString).\(fileExtension)")
        destination = dest
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 600
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        self.session = session
        var req = URLRequest(url: url)
        req.setValue("WallGo/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        return try await withCheckedThrowingContinuation { cont in
            continuation = cont
            let task = session.downloadTask(with: req)
            self.task = task
            task.resume()
        }
    }

    func cancel() {
        task?.cancel()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        DispatchQueue.main.async { self.onProgress?(fraction) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard let destination else {
            continuation?.resume(throwing: APIError.dataError)
            continuation = nil
            return
        }
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: location, to: destination)
            continuation?.resume(returning: destination)
        } catch {
            continuation?.resume(throwing: error)
        }
        continuation = nil
        session.finishTasksAndInvalidate()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didCompleteWithError error: Error?) {
        guard let error else { return }
        AppLog.shared.log("download error: \(error.localizedDescription)")
        continuation?.resume(throwing: error)
        continuation = nil
        session.finishTasksAndInvalidate()
    }
}
