import Foundation

/// Start offsets (UTF-16) of every line in a text, for fast line <-> offset mapping.
/// A trailing newline produces a final empty line (as editors display it).
/// `\n`, `\r\n` and `\r` all terminate lines.
struct LineIndex: Equatable {
    /// UTF-16 offset of the first character of each line. Never empty.
    private(set) var lineStarts: [Int] = [0]
    /// Total UTF-16 length of the indexed text.
    private(set) var length: Int = 0
    /// 0-based lines terminated by `\r\n` (2-unit terminator).
    private var crlfLines: Set<Int> = []

    init() {}

    init(_ text: NSString) {
        let n = text.length
        var starts: [Int] = [0]
        starts.reserveCapacity(n / 32 + 1)
        var crlf: Set<Int> = []
        let chunk = 16_384
        var buffer = [UInt16](repeating: 0, count: chunk)
        var pos = 0
        var prevCR = false
        while pos < n {
            let len = min(chunk, n - pos)
            buffer.withUnsafeMutableBufferPointer { buf in
                text.getCharacters(buf.baseAddress!, range: NSRange(location: pos, length: len))
                for k in 0..<len {
                    let c = buf[k]
                    if c == 10 {
                        if prevCR {
                            starts[starts.count - 1] = pos + k + 1
                            crlf.insert(starts.count - 2)
                        } else {
                            starts.append(pos + k + 1)
                        }
                        prevCR = false
                    } else if c == 13 {
                        starts.append(pos + k + 1); prevCR = true
                    } else {
                        prevCR = false
                    }
                }
            }
            pos += len
        }
        lineStarts = starts
        length = n
        crlfLines = crlf
    }

    init(_ text: String) { self.init(text as NSString) }

    var lineCount: Int { lineStarts.count }

    /// 0-based line containing UTF-16 `offset` (clamped).
    func line(at offset: Int) -> Int {
        if offset <= 0 { return 0 }
        var lo = 0, hi = lineStarts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lineStarts[mid] <= offset { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// UTF-16 range of 0-based `line` (clamped), optionally including its terminator.
    func range(ofLine line: Int, includingTerminator: Bool = false) -> NSRange {
        let l = max(0, min(line, lineStarts.count - 1))
        let start = lineStarts[l]
        let isLast = l + 1 >= lineStarts.count
        let nextStart = isLast ? length : lineStarts[l + 1]
        if includingTerminator || isLast { return NSRange(location: start, length: nextStart - start) }
        let term = crlfLines.contains(l) ? 2 : 1
        return NSRange(location: start, length: max(0, nextStart - term - start))
    }
}
