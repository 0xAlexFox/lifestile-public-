import Foundation

enum BodyPDFFile {
    /// Copies provider bytes into memory while the file coordinator and security scope are active.
    static func read(_ url: URL) throws -> Data {
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        try Task.checkCancellation()

        var coordinationError: NSError?
        var result: Result<Data, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { file in
            result = Result { try readBounded(file) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }

    private static func readBounded(_ file: URL) throws -> Data {
        let metadata = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard metadata.isRegularFile == true else { throw CocoaError(.fileReadUnknown) }
        let limit = InBodyPDFSource.maximumBytes
        if let size = metadata.fileSize, size > limit { throw InBodyPDFError.fileTooLarge }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var data = Data()
        while true {
            try Task.checkCancellation()
            guard let chunk = try handle.read(upToCount: min(128 * 1024, limit - data.count + 1)), !chunk.isEmpty else {
                return data
            }
            guard chunk.count <= limit - data.count else { throw InBodyPDFError.fileTooLarge }
            data.append(chunk)
        }
    }
}
