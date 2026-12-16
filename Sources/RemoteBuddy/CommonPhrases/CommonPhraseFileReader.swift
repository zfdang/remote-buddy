import Darwin
import Foundation

/// Reads at most the limit plus one byte from regular files only, rejecting
/// FIFOs, sockets, device nodes, and directories without blocking.
enum CommonPhraseFileReader {
    enum ReadError: Error, Equatable {
        case fileTooLarge
        case unsupportedFileType
    }

    static let maximumBytes = 4_000_000

    static func read(from url: URL, maximumBytes: Int = maximumBytes) throws -> Data {
        guard maximumBytes >= 0, maximumBytes < Int.max else { throw ReadError.fileTooLarge }
        guard url.isFileURL else { throw ReadError.unsupportedFileType }
        let fd = Darwin.open(url.path, O_RDONLY | O_NONBLOCK)
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        var statInfo = stat()
        guard fstat(fd, &statInfo) == 0 else {
            let code = Int(errno)
            Darwin.close(fd)
            throw NSError(domain: NSPOSIXErrorDomain, code: code)
        }
        guard (statInfo.st_mode & S_IFMT) == S_IFREG else {
            Darwin.close(fd)
            throw ReadError.unsupportedFileType
        }
        if statInfo.st_size > Int64(maximumBytes) {
            Darwin.close(fd)
            throw ReadError.fileTooLarge
        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var data = Data()
        while data.count <= maximumBytes {
            guard let chunk = try file.read(upToCount: min(64 * 1024, maximumBytes + 1 - data.count)),
                  !chunk.isEmpty else { return data }
            data.append(chunk)
        }
        throw ReadError.fileTooLarge
    }
}
