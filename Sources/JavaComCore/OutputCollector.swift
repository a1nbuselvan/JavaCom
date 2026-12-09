import Foundation

/// Thread-safe incremental UTF-8 stream collector with coalesced UI updates and a safety cap.
public final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: String
    private var pendingUTF8: [UInt8] = []
    private var lastEmit = DispatchTime.now()
    private var pendingFlush: DispatchWorkItem?
    private var hasUnemitted = false
    private var isClosed = false
    private var isTruncated = false
    private let maxCharacters: Int
    private let onUpdate: (String) -> Void

    public init(
        prefix: String,
        maxCharacters: Int = 4_000_000,
        onUpdate: @escaping (String) -> Void
    ) {
        self.buffer = prefix
        self.maxCharacters = maxCharacters
        self.onUpdate = onUpdate
    }

    public func append(data: Data) {
        guard !data.isEmpty else { return }
        lock.lock()
        if isTruncated || isClosed {
            lock.unlock()
            return
        }
        var bytes = pendingUTF8
        bytes.append(contentsOf: data)
        pendingUTF8.removeAll(keepingCapacity: true)

        let splitIndex = Self.completeUTF8PrefixEnd(in: bytes)
        if splitIndex < bytes.count {
            pendingUTF8 = Array(bytes[splitIndex...])
        }
        let decoded = splitIndex > 0 ? String(decoding: bytes[0..<splitIndex], as: UTF8.self) : ""
        let snapshot = appendLocked(decoded)
        lock.unlock()
        if let snapshot { onUpdate(snapshot) }
    }

    public func append(text: String) {
        guard !text.isEmpty else { return }
        lock.lock()
        if isTruncated || isClosed {
            lock.unlock()
            return
        }
        let snapshot = appendLocked(text)
        lock.unlock()
        if let snapshot { onUpdate(snapshot) }
    }

    public func reset(to newText: String) {
        lock.lock()
        pendingFlush?.cancel()
        pendingFlush = nil
        buffer = newText
        pendingUTF8.removeAll(keepingCapacity: true)
        isTruncated = false
        hasUnemitted = false
        lastEmit = DispatchTime.now()
        lock.unlock()
    }

    public func finishStreaming() {
        lock.lock()
        isClosed = true
        pendingFlush?.cancel()
        pendingFlush = nil
        if !pendingUTF8.isEmpty, !isTruncated {
            let tail = String(decoding: pendingUTF8, as: UTF8.self)
            pendingUTF8.removeAll()
            _ = appendStringCapped(tail)
        }
        hasUnemitted = false
        lock.unlock()
    }

    public func currentText() -> String {
        lock.lock()
        defer { lock.unlock() }
        return buffer
    }

    private func appendLocked(_ chunk: String) -> String? {
        guard !chunk.isEmpty else { return nil }
        let didAppend = appendStringCapped(chunk)
        guard didAppend else { return nil }

        let now = DispatchTime.now()
        if now.uptimeNanoseconds - lastEmit.uptimeNanoseconds >= 40_000_000 || isTruncated {
            pendingFlush?.cancel()
            pendingFlush = nil
            hasUnemitted = false
            lastEmit = now
            return buffer
        }

        hasUnemitted = true
        if pendingFlush == nil {
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.lock.lock()
                self.pendingFlush = nil
                guard !self.isClosed, self.hasUnemitted else {
                    self.lock.unlock()
                    return
                }
                self.hasUnemitted = false
                self.lastEmit = DispatchTime.now()
                let snapshot = self.buffer
                self.lock.unlock()
                self.onUpdate(snapshot)
            }
            pendingFlush = work
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.04, execute: work)
        }
        return nil
    }

    private func appendStringCapped(_ chunk: String) -> Bool {
        if isTruncated { return false }
        if buffer.count + chunk.count <= maxCharacters {
            buffer += chunk
            return true
        }
        let remaining = max(0, maxCharacters - buffer.count)
        if remaining > 0 {
            buffer += chunk.prefix(remaining)
        }
        buffer += "\n… [output truncated after \(maxCharacters) characters]\n"
        isTruncated = true
        return true
    }

    private static func completeUTF8PrefixEnd(in bytes: [UInt8]) -> Int {
        let count = bytes.count
        guard count > 0 else { return 0 }

        var trailingContinuations = 0
        var idx = count - 1
        while idx >= 0 && trailingContinuations < 3 && (bytes[idx] & 0xC0) == 0x80 {
            trailingContinuations += 1
            idx -= 1
        }
        guard idx >= 0 else { return count }

        let lead = bytes[idx]
        let expectedLength: Int
        if lead < 0x80 {
            return count
        } else if (lead & 0xE0) == 0xC0 {
            expectedLength = 2
        } else if (lead & 0xF0) == 0xE0 {
            expectedLength = 3
        } else if (lead & 0xF8) == 0xF0 {
            expectedLength = 4
        } else {
            return count
        }

        let available = count - idx
        return available < expectedLength ? idx : count
    }
}
