import Darwin
import Foundation

public enum ZstdError: Error, LocalizedError {
    case libraryNotFound
    case decompressionFailed(Int)

    public var errorDescription: String? {
        switch self {
        case .libraryNotFound:
            return "libzstd.dylib not found (install via Homebrew: brew install zstd)"
        case .decompressionFailed(let code):
            return "Zstandard decompression failed (code \(code))"
        }
    }
}

/// Zero-dependency runtime loader for `libzstd.dylib` (`ZSTD_decompress` & `ZSTD_isError`).
public enum ZstdCodec {
    private typealias DecompressFn = @convention(c) (
        UnsafeMutableRawPointer?, Int, UnsafeRawPointer?, Int
    ) -> Int
    private typealias IsErrorFn = @convention(c) (Int) -> UInt32

    private struct Handle: @unchecked Sendable {
        let decompress: DecompressFn
        let isError: IsErrorFn
    }

    private static let loaded: Handle? = {
        let candidates = [
            "/opt/homebrew/lib/libzstd.dylib",
            "/usr/local/lib/libzstd.dylib",
            "libzstd.dylib",
        ]
        for path in candidates {
            if let lib = dlopen(path, RTLD_NOW | RTLD_LOCAL),
               let symDecompress = dlsym(lib, "ZSTD_decompress"),
               let symIsError = dlsym(lib, "ZSTD_isError")
            {
                return Handle(
                    decompress: unsafeBitCast(symDecompress, to: DecompressFn.self),
                    isError: unsafeBitCast(symIsError, to: IsErrorFn.self)
                )
            }
        }
        return nil
    }()

    public static var isAvailable: Bool {
        loaded != nil
    }

    public static func decompress(_ compressed: Data, expectedSize: Int) throws -> Data {
        guard let handle = loaded else {
            throw ZstdError.libraryNotFound
        }
        guard expectedSize > 0, expectedSize <= 64 * 1024 * 1024 else {
            throw ZstdError.decompressionFailed(-1)
        }

        var output = Data(count: expectedSize)
        let result: Int = output.withUnsafeMutableBytes { dst in
            compressed.withUnsafeBytes { src in
                handle.decompress(dst.baseAddress, expectedSize, src.baseAddress, compressed.count)
            }
        }

        if handle.isError(result) != 0 {
            throw ZstdError.decompressionFailed(result)
        }
        if result < expectedSize {
            output.count = result
        }
        return output
    }
}
