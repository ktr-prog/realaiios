import Foundation

#if HAVE_ORT
// Minimal stand-ins for the ONNX Runtime Objective-C classes, built on ort_bridge.c.

enum ORTLoggingLevel { case warning }
enum ORTTensorElementDataType { case float, int64 }

final class ORTEnv {
    let handle: UnsafeMutableRawPointer
    init(loggingLevel: ORTLoggingLevel) throws {
        var err = [CChar](repeating: 0, count: 512)
        guard let h = ra_ort_env(&err, Int32(err.count)) else { throw AppError("ONNX Runtime: " + String(cString: err)) }
        handle = h
    }
}

final class ORTSessionOptions {
    var threads: Int32 = 2
    init() throws {}
    func setIntraOpNumThreads(_ n: Int32) throws { threads = n }
}

final class ORTValue {
    let data: Data
    let type: ORTTensorElementDataType
    let shape: [Int64]

    init(tensorData: NSMutableData, elementType: ORTTensorElementDataType, shape: [NSNumber]) throws {
        self.data = tensorData as Data
        self.type = elementType
        self.shape = shape.map { $0.int64Value }
    }

    init(floats: Data, shape: [Int64]) {
        self.data = floats
        self.type = .float
        self.shape = shape
    }

    func tensorData() throws -> NSMutableData {
        return NSMutableData(data: data)
    }
}

final class ORTSession {
    private let handle: UnsafeMutableRawPointer

    init(env: ORTEnv, modelPath: String, sessionOptions: ORTSessionOptions) throws {
        var err = [CChar](repeating: 0, count: 1024)
        guard let h = ra_ort_session(env.handle, modelPath, sessionOptions.threads, &err, Int32(err.count)) else {
            throw AppError("Modell \((modelPath as NSString).lastPathComponent): " + String(cString: err))
        }
        handle = h
    }

    deinit { ra_ort_release_session(handle) }

    func run(withInputs inputs: [String: ORTValue], outputNames: Set<String>, runOptions: Any?) throws -> [String: ORTValue] {
        var result: [String: ORTValue] = [:]
        let entries = Array(inputs)
        for outName in outputNames {
            let cNames = entries.map { strdup($0.key) }
            defer { cNames.forEach { free($0) } }
            var namePtrs: [UnsafePointer<CChar>?] = cNames.map { UnsafePointer($0) }
            var types: [Int32] = entries.map { $0.value.type == .int64 ? 1 : 0 }
            var ranks: [Int32] = entries.map { Int32($0.value.shape.count) }
            // Stable copies of data and shapes for the duration of the call.
            let dataBufs: [UnsafeMutableRawPointer] = entries.map { e in
                let p = UnsafeMutableRawPointer.allocate(byteCount: max(e.value.data.count, 1), alignment: 16)
                e.value.data.copyBytes(to: p.assumingMemoryBound(to: UInt8.self), count: e.value.data.count)
                return p
            }
            let shapeBufs: [UnsafeMutablePointer<Int64>] = entries.map { e in
                let p = UnsafeMutablePointer<Int64>.allocate(capacity: max(e.value.shape.count, 1))
                for (i, d) in e.value.shape.enumerated() { p[i] = d }
                return p
            }
            defer {
                dataBufs.forEach { $0.deallocate() }
                shapeBufs.forEach { $0.deallocate() }
            }
            var dataPtrs: [UnsafeRawPointer?] = dataBufs.map { UnsafeRawPointer($0) }
            var shapePtrs: [UnsafePointer<Int64>?] = shapeBufs.map { UnsafePointer($0) }
            var out: UnsafeMutablePointer<Float>? = nil
            var count: Int64 = 0
            var outShape = [Int64](repeating: 0, count: 8)
            var outRank: Int32 = 0
            var err = [CChar](repeating: 0, count: 1024)
            let rc = ra_ort_run(handle, Int32(entries.count), &namePtrs, &types, &dataPtrs, &shapePtrs, &ranks,
                                outName, &out, &count, &outShape, &outRank, &err, Int32(err.count))
            if rc != 0 || out == nil { throw AppError("ONNX-Lauf (\(outName)): " + String(cString: err)) }
            let data = Data(bytes: out!, count: Int(count) * MemoryLayout<Float>.size)
            ra_ort_free(out)
            result[outName] = ORTValue(floats: data, shape: Array(outShape.prefix(Int(outRank))))
        }
        return result
    }
}
#endif
