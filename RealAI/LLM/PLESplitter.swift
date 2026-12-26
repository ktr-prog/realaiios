import Foundation

/// Moves Gemma 4's per-layer embedding table ("per_layer_token_embd") out of the GGUF file into a side file
/// (k-AI.ple). The patched llama.cpp reads single rows from it with pread, so the table (1–2 GB) never has to
/// be mapped into the app's address space, which iOS 12 keeps small. Done once, in place, on the device.
enum PLESplitter {
    static let tensorName = "per_layer_token_embd.weight"
    static let headerSize = 64

    struct Tensor {
        let name: String
        let type: UInt32
        var dims: [UInt64]
        var offset: UInt64
        let dimsPos: Int        // file position of dims[0]
        let offsetPos: Int      // file position of the offset field
    }

    struct Layout {
        var tensors: [Tensor]
        let dataStart: UInt64
        let alignment: UInt64
        let fileSize: UInt64
    }

    enum State {
        case notNeeded          // no per-layer table (e.g. other models)
        case needed(bytes: UInt64)
        case done               // table already in the side file
        case missingSideFile    // converted model without its k-AI.ple
    }

    static func sideURL(for model: URL) -> URL {
        return model.deletingPathExtension().appendingPathExtension("ple")
    }

    static func isValidSideFile(_ url: URL) -> Bool {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var magic = [UInt8](repeating: 0, count: 4)
        return pread(fd, &magic, 4, 0) == 4 && magic == Array("KPLE".utf8)
    }

    // MARK: Reading the GGUF header

    static func readLayout(_ url: URL) throws -> Layout {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { throw AppError("Modelldatei kann nicht geöffnet werden.") }
        defer { close(fd) }
        var st = stat()
        fstat(fd, &st)
        let fileSize = UInt64(st.st_size)
        let headLength = Int(min(fileSize, 96 * 1024 * 1024))
        var head = [UInt8](repeating: 0, count: headLength)
        guard pread(fd, &head, headLength, 0) == headLength else { throw AppError("Modelldatei kann nicht gelesen werden.") }

        var pos = 0
        func need(_ n: Int) throws { if pos + n > head.count { throw AppError("Kopf der Modelldatei ist zu groß oder beschädigt.") } }
        func u32() throws -> UInt32 {
            try need(4)
            let v = UInt32(head[pos]) | UInt32(head[pos + 1]) << 8 | UInt32(head[pos + 2]) << 16 | UInt32(head[pos + 3]) << 24
            pos += 4
            return v
        }
        func u64() throws -> UInt64 {
            let lo = UInt64(try u32())
            let hi = UInt64(try u32())
            return lo | hi << 32
        }
        func string() throws -> String {
            let n = Int(try u64())
            try need(n)
            let s = String(decoding: head[pos..<(pos + n)], as: UTF8.self)
            pos += n
            return s
        }
        let fixed: [UInt32: Int] = [0: 1, 1: 1, 2: 2, 3: 2, 4: 4, 5: 4, 6: 4, 7: 1, 10: 8, 11: 8, 12: 8]
        func skip(_ type: UInt32) throws {
            if type == 8 {
                _ = try string()
            } else if type == 9 {
                let itemType = try u32()
                let count = try u64()
                if let size = fixed[itemType] {
                    let total = Int(count) * size
                    try need(total)
                    pos += total
                } else {
                    for _ in 0..<count { try skip(itemType) }
                }
            } else if let size = fixed[type] {
                try need(size)
                pos += size
            } else {
                throw AppError("Unbekannter Eintrag im Modellkopf.")
            }
        }

        guard head.count >= 24, Array(head[0..<4]) == Array("GGUF".utf8) else { throw AppError("Keine GGUF-Datei.") }
        pos = 4
        _ = try u32()                       // version
        let tensorCount = try u64()
        let kvCount = try u64()
        var alignment: UInt64 = 32
        for _ in 0..<kvCount {
            let key = try string()
            let type = try u32()
            if key == "general.alignment" && type == 4 { alignment = UInt64(try u32()) } else { try skip(type) }
        }
        var tensors: [Tensor] = []
        for _ in 0..<tensorCount {
            let name = try string()
            let nd = Int(try u32())
            let dimsPos = pos
            var dims: [UInt64] = []
            for _ in 0..<nd { dims.append(try u64()) }
            let type = try u32()
            let offsetPos = pos
            let offset = try u64()
            tensors.append(Tensor(name: name, type: type, dims: dims, offset: offset, dimsPos: dimsPos, offsetPos: offsetPos))
        }
        let dataStart = (UInt64(pos) + alignment - 1) / alignment * alignment
        return Layout(tensors: tensors, dataStart: dataStart, alignment: max(1, alignment), fileSize: fileSize)
    }

    static func state(model: URL) -> State {
        guard let layout = try? readLayout(model),
              let t = layout.tensors.first(where: { $0.name == tensorName }), t.dims.count == 2 else { return .notNeeded }
        if t.dims[1] <= 1 {
            return isValidSideFile(sideURL(for: model)) ? .done : .missingSideFile
        }
        let sorted = layout.tensors.sorted { $0.offset < $1.offset }
        let next = sorted.first(where: { $0.offset > t.offset })?.offset ?? (layout.fileSize - layout.dataStart)
        return .needed(bytes: next - t.offset)
    }

    // MARK: Splitting

    /// Writes the side file, then removes the table from the model file in place (keeping one row).
    /// `progress` is called on the calling queue with 0...1.
    static func split(model: URL, progress: (Double) -> Void) throws {
        var layout = try readLayout(model)
        guard let index = layout.tensors.firstIndex(where: { $0.name == tensorName }) else { return }
        let ple = layout.tensors[index]
        guard ple.dims.count == 2, ple.dims[1] > 1 else { return }
        let rows = ple.dims[1]
        let sorted = layout.tensors.sorted { $0.offset < $1.offset }
        let dataEnd = layout.fileSize - layout.dataStart
        let nextOffset = sorted.first(where: { $0.offset > ple.offset })?.offset ?? dataEnd
        let fullBytes = nextOffset - ple.offset
        let rowBytes = fullBytes / rows
        guard rowBytes > 0 else { throw AppError("Unerwarteter Aufbau der Tabelle.") }
        let shift = (fullBytes - rowBytes) / layout.alignment * layout.alignment
        let pleStart = layout.dataStart + ple.offset
        let tailStart = layout.dataStart + nextOffset
        let tailBytes = layout.fileSize - tailStart

        // free space check (side file needs as much as the table)
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: model.deletingLastPathComponent().path),
           let free = attrs[.systemFreeSize] as? NSNumber, free.uint64Value < fullBytes + 50_000_000 {
            let gb = String(format: "%.1f", Double(fullBytes) / 1_073_741_824)
            throw AppError("Für die Vorbereitung werden etwa \(gb) GB freier Speicher gebraucht.")
        }

        let fd = open(model.path, O_RDWR)
        guard fd >= 0 else { throw AppError("Modelldatei kann nicht geöffnet werden.") }
        defer { close(fd) }
        let side = sideURL(for: model)
        let tmpSide = side.appendingPathExtension("tmp")
        try? FileManager.default.removeItem(at: tmpSide)
        let sfd = open(tmpSide.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard sfd >= 0 else { throw AppError("Hilfsdatei kann nicht angelegt werden.") }

        let total = Double(fullBytes + tailBytes)
        var done = 0.0
        let chunk = 4 * 1024 * 1024
        var buffer = [UInt8](repeating: 0, count: chunk)

        // 1. side file: header + all rows (the model file is only read here, so this step is safe to interrupt)
        var header = [UInt8](repeating: 0, count: headerSize)
        func put(_ value: UInt64, at offset: Int, bytes: Int) {
            for i in 0..<bytes { header[offset + i] = UInt8((value >> (8 * UInt64(i))) & 0xff) }
        }
        header[0..<4] = ArraySlice(Array("KPLE".utf8))
        put(1, at: 4, bytes: 4)
        put(UInt64(ple.type), at: 8, bytes: 4)
        put(ple.dims[0], at: 16, bytes: 8)
        put(rows, at: 24, bytes: 8)
        put(rowBytes, at: 32, bytes: 8)
        let dataBytes = rowBytes * rows
        var ok = pwrite(sfd, header, headerSize, 0) == headerSize
        var copied: UInt64 = 0
        while ok && copied < dataBytes {
            let n = Int(min(UInt64(chunk), dataBytes - copied))
            ok = pread(fd, &buffer, n, off_t(pleStart + copied)) == n
                && pwrite(sfd, buffer, n, off_t(UInt64(headerSize) + copied)) == n
            copied += UInt64(n)
            done += Double(n)
            progress(done / total)
        }
        ok = ok && fsync(sfd) == 0
        close(sfd)
        guard ok else {
            try? FileManager.default.removeItem(at: tmpSide)
            throw AppError("Schreiben der Hilfsdatei fehlgeschlagen (Speicher voll?).")
        }
        try? FileManager.default.removeItem(at: side)
        try FileManager.default.moveItem(at: tmpSide, to: side)

        // 2. compact the model file: move everything after the table forward (from here on the file is changed)
        UserDefaults.standard.set(true, forKey: "k-AI-split-running")
        var moved: UInt64 = 0
        while moved < tailBytes {
            let n = Int(min(UInt64(chunk), tailBytes - moved))
            let src = tailStart + moved
            guard pread(fd, &buffer, n, off_t(src)) == n, pwrite(fd, buffer, n, off_t(src - shift)) == n else {
                throw AppError("Umbau fehlgeschlagen. Bitte das Modell neu laden.")
            }
            moved += UInt64(n)
            done += Double(n)
            progress(done / total)
        }

        // 3. header: table has 1 row now, later tensors start `shift` bytes earlier
        func write64(_ value: UInt64, at position: Int) -> Bool {
            var v = value.littleEndian
            return withUnsafeBytes(of: &v) { pwrite(fd, $0.baseAddress, 8, off_t(position)) } == 8
        }
        var headerOK = write64(1, at: ple.dimsPos + 8)
        for i in layout.tensors.indices where layout.tensors[i].offset > ple.offset {
            layout.tensors[i].offset -= shift
            headerOK = headerOK && write64(layout.tensors[i].offset, at: layout.tensors[i].offsetPos)
        }
        guard headerOK, ftruncate(fd, off_t(layout.fileSize - shift)) == 0, fsync(fd) == 0 else {
            throw AppError("Umbau fehlgeschlagen. Bitte das Modell neu laden.")
        }
        UserDefaults.standard.set(false, forKey: "k-AI-split-running")
        progress(1)
    }

    static var wasInterrupted: Bool {
        return UserDefaults.standard.bool(forKey: "k-AI-split-running")
    }
}
