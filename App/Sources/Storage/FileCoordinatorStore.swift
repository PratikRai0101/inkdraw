import Foundation

/// `NSFileCoordinator` / `NSFilePresenter` wrapper for the zero-lock-in
/// filesystem store (ADR-0003). Reads and atomic temp-file writes are
/// coordinated with iCloud Drive and third-party sync, and external changes
/// are reported back to the owning `DocumentSession`.
@MainActor
final class FileCoordinatorStore {

    private var presenter: ResourceFilePresenter?
    /// Fires (on the main actor) when the presented file or any subitem of a
    /// presented package changes on disk.
    var onExternalChange: (() -> Void)?

    // MARK: - Presented item monitoring

    func startPresenting(url: URL, onChange: @escaping @MainActor () -> Void) {
        stopPresenting()
        self.onExternalChange = onChange
        let presenter = ResourceFilePresenter(url: url) { [weak self] in
            Task { @MainActor [weak self] in
                self?.onExternalChange?()
            }
        }
        NSFileCoordinator.addFilePresenter(presenter)
        self.presenter = presenter
    }

    func stopPresenting() {
        if let presenter {
            NSFileCoordinator.removeFilePresenter(presenter)
        }
        presenter = nil
        onExternalChange = nil
    }

    // MARK: - Coordinated reads

    nonisolated static func coordinatedRead(from url: URL) throws -> Data {
        var coordinatorError: NSError?
        var outcome: Result<Data, Error>?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(
            readingItemAt: url,
            options: [],
            error: &coordinatorError
        ) { readURL in
            outcome = Result { try Data(contentsOf: readURL) }
        }
        if let coordinatorError {
            throw coordinatorError
        }
        guard let outcome else {
            throw CocoaError(.fileReadUnknown)
        }
        return try outcome.get()
    }

    /// Coordinates a read accessor against a directory package (e.g. `.inkbook`).
    nonisolated static func coordinatedReadPackage<T>(
        at url: URL,
        _ body: (URL) throws -> T
    ) throws -> T {
        var coordinatorError: NSError?
        var outcome: Result<T, Error>?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(
            readingItemAt: url,
            options: [],
            error: &coordinatorError
        ) { readURL in
            outcome = Result { try body(readURL) }
        }
        if let coordinatorError {
            throw coordinatorError
        }
        guard let outcome else {
            throw CocoaError(.fileReadUnknown)
        }
        return try outcome.get()
    }

    // MARK: - Coordinated atomic writes

    /// Coordinates an atomic temp-file swap write of `data` to `url`.
    nonisolated static func coordinatedWrite(_ data: Data, to url: URL) throws {
        var coordinatorError: NSError?
        var outcome: Result<Void, Error>?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(
            writingItemAt: url,
            options: .forReplacing,
            error: &coordinatorError
        ) { writeURL in
            outcome = Result { try atomicWrite(data, to: writeURL) }
        }
        if let coordinatorError {
            throw coordinatorError
        }
        guard let outcome else {
            throw CocoaError(.fileWriteUnknown)
        }
        try outcome.get()
    }

    /// Coordinates an incremental package write (manifest + dirty pages).
    nonisolated static func coordinatedWritePackage(
        at url: URL,
        _ write: (URL) throws -> Void
    ) throws {
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: url.path) {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        }
        var coordinatorError: NSError?
        var outcome: Result<Void, Error>?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(
            writingItemAt: url,
            options: .forReplacing,
            error: &coordinatorError
        ) { writeURL in
            outcome = Result { try write(writeURL) }
        }
        if let coordinatorError {
            throw coordinatorError
        }
        guard let outcome else {
            throw CocoaError(.fileWriteUnknown)
        }
        try outcome.get()
    }

    nonisolated static func coordinatedMove(from source: URL, to destination: URL) throws {
        var coordinatorError: NSError?
        var outcome: Result<Void, Error>?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(
            writingItemAt: source,
            options: .forMoving,
            error: &coordinatorError
        ) { sourceURL in
            var secondError: NSError?
            coordinator.coordinate(
                writingItemAt: destination,
                options: .forReplacing,
                error: &secondError
            ) { destinationURL in
                outcome = Result {
                    try FileManager.default.moveItem(at: sourceURL, to: destinationURL)
                }
            }
            if let secondError, outcome == nil {
                outcome = .failure(secondError)
            }
        }
        if let coordinatorError {
            throw coordinatorError
        }
        guard let outcome else {
            throw CocoaError(.fileWriteUnknown)
        }
        try outcome.get()
    }

    nonisolated static func coordinatedDelete(_ url: URL) throws {
        var coordinatorError: NSError?
        var outcome: Result<Void, Error>?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(
            writingItemAt: url,
            options: .forDeleting,
            error: &coordinatorError
        ) { deleteURL in
            outcome = Result {
                if FileManager.default.fileExists(atPath: deleteURL.path) {
                    try FileManager.default.removeItem(at: deleteURL)
                }
            }
        }
        if let coordinatorError {
            throw coordinatorError
        }
        guard let outcome else {
            throw CocoaError(.fileWriteUnknown)
        }
        try outcome.get()
    }

    // MARK: - Atomic temp-file swap

    nonisolated static func atomicWrite(_ data: Data, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let tempURL = directory.appendingPathComponent(
            ".\(url.lastPathComponent).\(UUID().uuidString).tmp"
        )
        try data.write(to: tempURL, options: .atomic)
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: tempURL)
            } else {
                try FileManager.default.moveItem(at: tempURL, to: url)
            }
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw error
        }
    }
}

// MARK: - NSFilePresenter bridge

/// Non-actor-isolated presenter object so `NSFilePresenter` callbacks arrive on
/// its own operation queue before hopping to the main actor.
private final class ResourceFilePresenter: NSObject, NSFilePresenter, @unchecked Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue: OperationQueue
    private let onChange: @Sendable () -> Void

    init(url: URL, onChange: @escaping @Sendable () -> Void) {
        self.presentedItemURL = url
        let queue = OperationQueue()
        queue.name = "com.inkdraw.file-presenter"
        queue.maxConcurrentOperationCount = 1
        self.presentedItemOperationQueue = queue
        self.onChange = onChange
        super.init()
    }

    func presentedItemDidChange() {
        onChange()
    }

    func presentedSubitemDidChange(at url: URL) {
        onChange()
    }
}
