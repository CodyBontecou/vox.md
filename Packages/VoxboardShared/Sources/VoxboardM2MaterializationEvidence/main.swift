import CoreFoundation
import CryptoKit
import Darwin
import Foundation
import VoxCoreGenerated

private let maximumChunkBytes = 1_048_576
private var failureStage = "startup"

private func canonicalJSONString(_ value: String) throws -> String {
    let wrapped = try JSONSerialization.data(
        withJSONObject: [value],
        options: [.withoutEscapingSlashes]
    )
    guard wrapped.count >= 2 else {
        throw NSError(domain: "VoxboardM2MaterializationEvidence", code: 65)
    }
    return String(decoding: wrapped.dropFirst().dropLast(), as: UTF8.self)
}

private func canonicalJSONFragment(_ value: Any, depth: Int) throws -> String {
    let indentation = String(repeating: " ", count: depth * 2)
    let childIndentation = indentation + "  "
    if value is NSNull { return "null" }
    if let string = value as? String { return try canonicalJSONString(string) }
    if let number = value as? NSNumber {
        if CFGetTypeID(number) == CFBooleanGetTypeID() {
            return number.boolValue ? "true" : "false"
        }
        guard CFNumberIsFloatType(number) == false else {
            throw NSError(domain: "VoxboardM2MaterializationEvidence", code: 66)
        }
        return number.stringValue
    }
    if let array = value as? [Any] {
        guard !array.isEmpty else { return "[]" }
        let values = try array.map {
            childIndentation + (try canonicalJSONFragment($0, depth: depth + 1))
        }
        return "[\n" + values.joined(separator: ",\n") + "\n" + indentation + "]"
    }
    if let object = value as? [String: Any] {
        guard !object.isEmpty else { return "{}" }
        let values = try object.keys.sorted().map { key in
            let encodedKey = try canonicalJSONString(key)
            let encodedValue = try canonicalJSONFragment(object[key]!, depth: depth + 1)
            return "\(childIndentation)\(encodedKey): \(encodedValue)"
        }
        return "{\n" + values.joined(separator: ",\n") + "\n" + indentation + "}"
    }
    throw NSError(domain: "VoxboardM2MaterializationEvidence", code: 67)
}

private func canonicalJSON(_ value: Any) throws -> Data {
    Data((try canonicalJSONFragment(value, depth: 0) + "\n").utf8)
}

private func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

private struct ResidentMemory {
    let currentBytes: UInt64
    let lifetimePeakBytes: UInt64
}

private func residentMemory() -> ResidentMemory {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(
        MemoryLayout<mach_task_basic_info_data_t>.size / MemoryLayout<natural_t>.size
    )
    let result = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
        }
    }
    precondition(result == KERN_SUCCESS, "resident-size sampling failed")
    return ResidentMemory(
        currentBytes: UInt64(info.resident_size),
        lifetimePeakBytes: UInt64(info.resident_size_max)
    )
}

private struct MemoryFootprint {
    let currentBytes: UInt64
    let lifetimePeakBytes: UInt64
}

/// Memory this process is charged for. Unlike resident size, it ignores clean
/// file pages (the mapped input) and still counts compressed or swapped pages,
/// so memory pressure from other processes cannot move it.
private func memoryFootprint() -> MemoryFootprint {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(
        MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size
    )
    let result = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    precondition(result == KERN_SUCCESS, "footprint sampling failed")
    return MemoryFootprint(
        currentBytes: UInt64(info.phys_footprint),
        lifetimePeakBytes: UInt64(max(0, info.ledger_phys_footprint_peak))
    )
}

/// Exercise the kernel's peak accounting with memory that disappears before the
/// final observation. This runs in its own process, outside measured sessions.
private func verifyResidentMemoryPeak() throws {
    let byteCount = 64 * 1_048_576
    let baseline = residentMemory()
    guard let allocation = mmap(nil, byteCount, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0),
          allocation != MAP_FAILED else {
        throw NSError(domain: "RSSKernelPeak", code: 1)
    }
    memset(allocation, 1, byteCount)
    let allocated = residentMemory()
    guard munmap(allocation, byteCount) == 0 else {
        throw NSError(domain: "RSSKernelPeak", code: 2)
    }
    let released = residentMemory()
    guard allocated.currentBytes >= baseline.currentBytes + UInt64(byteCount / 2),
          released.currentBytes + UInt64(byteCount / 2) < allocated.currentBytes,
          released.lifetimePeakBytes >= allocated.currentBytes else {
        throw NSError(domain: "RSSKernelPeak", code: 3)
    }
    print("Kernel RSS peak verification passed: transient allocation retained after unmapping")
}

private func preparation() throws -> (Data, [String: Any]) {
    let value: [String: Any] = [
        "calendar": "gregorian",
        "captureSource": "app",
        "contractVersion": 1,
        "createdAtEpochMilliseconds": 1_700_000_000_000 as Int64,
        "invocation": ["locationOutcome": "notRequested", "originRecordingID": NSNull(), "sequence": 1],
        "locale": "en-US",
        "operation": "newNote",
        "payloads": [["id": "22222222-2222-4222-8222-222222222222", "kind": "text", "text": "M2 synthetic materialization"]],
        "pins": ["coreVersion": "0.1.0-alpha.1", "modelProfileID": NSNull(), "modelRevision": NSNull(), "profileID": "apple-parity-v1", "profileVersion": 1, "rendererRevision": "swift-legacy-m0"],
        "preset": [
            "destinationPolicy": ["capabilityClass": "userVault", "capabilityReference": "synthetic", "expectedCaseSensitivity": "sensitive"],
            "id": "33333333-3333-4333-8333-333333333333",
            "metadataPolicy": ["finalNewline": true, "frontmatterMode": "merge", "lineEnding": "lf", "orderedFields": [], "templatePolicy": "frozenObservation"],
            "retryMarkerPolicy": "none",
            "revision": 1,
            "routePolicy": ["attachmentFolder": [], "collisionPolicy": "deterministicSuffix", "extensionPolicy": "markdownDotMd", "logicalFolder": ["Inbox"], "noteNameTemplate": "m2-evidence"],
            "snapshotHash": String(repeating: "a", count: 64),
            "templateFreezePoint": "firstPreparation",
        ],
        "requestID": "11111111-1111-4111-8111-111111111111",
        "timezone": "UTC",
    ]
    return (try canonicalJSON(value), value)
}

// Exercises the generated Swift consumer against the real host Rust library.
// This is a synthetic boundary check, not model/device or performance qualification.
private func verifyHeadingFailureBoundary() throws {
    let stream = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
    let cases: [(String, Data, VoxCoreError)] = [
        ("existingNoteHeading", Data("## Another heading\n\nPrivate content".utf8), .HeadingNotFound),
        ("rollingNote", Data("```md\n## Private selector\n```".utf8), .HeadingNotFound),
        ("existingNoteHeading", Data([0xff]), .InvalidControl),
    ]
    for (operation, bytes, expectedError) in cases {
        var (_, input) = try preparation()
        input["operation"] = operation
        var preset = input["preset"] as! [String: Any]
        var metadata = preset["metadataPolicy"] as! [String: Any]
        metadata["templatePolicy"] = "none"
        preset["metadataPolicy"] = metadata
        var route = preset["routePolicy"] as! [String: Any]
        route["collisionPolicy"] = "reuseIfHashMatches"
        route["placement"] = "beneathHeading"
        route["headingTitle"] = "Private selector"
        route["headingLevel"] = 2
        route["missingHeadingBehavior"] = "fail"
        if operation == "rollingNote" { route["rollingPeriod"] = "daily" }
        preset["routePolicy"] = route
        input["preset"] = preset
        let prepared = try corePrepare(preparationJson: canonicalJSON(input))
        let requirements = try JSONSerialization.jsonObject(with: prepared) as! [String: Any]
        let observation = (requirements["observations"] as! [[String: Any]])[0]
        input["controlByteCount"] = 1
        input["preparationRevision"] = 1
        input["snapshotHash"] = requirements["snapshotHash"]!
        input["session"] = ["inputOrdering": "observation-list-then-sequence", "maximumAggregateObservationBytes": 268_435_456, "maximumChunkBytes": maximumChunkBytes, "singleFinalize": true, "singleSeal": true]
        input["observations"] = [["kind": "existingNote", "observationID": observation["id"]!, "status": "present", "logicalPath": observation["logicalPath"]!, "length": bytes.count, "sha256": sha256(bytes), "byteStreamID": stream]]
        let session = try coreStartMaterialization(controlJson: canonicalJSON(input))
        try session.pushObservation(streamId: stream, sequence: 0, bytes: bytes, eof: true)
        do {
            _ = try session.seal()
            throw NSError(domain: "HeadingBoundaryCheck", code: 1)
        } catch let error as VoxCoreError {
            guard error == expectedError else { throw error }
        }
        do {
            _ = try session.drain(artifactId: stream, sequence: 0, maximumBytes: 1024)
            throw NSError(domain: "HeadingBoundaryCheck", code: 2)
        } catch let error as VoxCoreError {
            guard error == .SessionTerminal else { throw error }
        }
    }
    print("Swift/Rust heading boundary passed: 3 real native sessions; typed failures and no prepared output")
}

private func main() throws {
    if CommandLine.arguments.dropFirst() == ["--verify-heading-not-found"] {
        try verifyHeadingFailureBoundary()
        return
    }
    if CommandLine.arguments.dropFirst() == ["--verify-rss-high-water"] {
        try verifyResidentMemoryPeak()
        return
    }
    guard CommandLine.arguments.count == 5 else {
        throw NSError(domain: "VoxboardM2MaterializationEvidence", code: 64)
    }
    failureStage = "control"
    let benchmarkControlURL = URL(fileURLWithPath: CommandLine.arguments[1])
    let inputURL = URL(fileURLWithPath: CommandLine.arguments[2])
    let outputURL = URL(fileURLWithPath: CommandLine.arguments[3])
    let reportURL = URL(fileURLWithPath: CommandLine.arguments[4])
    let benchmark = try JSONSerialization.jsonObject(with: Data(contentsOf: benchmarkControlURL)) as! [String: Any]
    let expectedBytes = benchmark["streamBytes"] as! Int
    let inputData = try Data(contentsOf: inputURL, options: [.mappedIfSafe])
    guard inputData.count == expectedBytes else { throw NSError(domain: "VoxboardM2MaterializationEvidence", code: 2) }

    let inputHash = sha256(inputData)
    failureStage = "prepare"
    let (preparationData, preparationValue) = try preparation()
    let requirementsData = try corePrepare(preparationJson: preparationData)
    let requirements = try JSONSerialization.jsonObject(with: requirementsData) as! [String: Any]
    let required = requirements["observations"] as! [[String: Any]]
    let emptyPathsData = try canonicalJSON([])
    let materialization: [String: Any] = [
        "calendar": preparationValue["calendar"]!, "captureSource": preparationValue["captureSource"]!, "contractVersion": 1,
        "controlByteCount": 1, "createdAtEpochMilliseconds": preparationValue["createdAtEpochMilliseconds"]!,
        "invocation": preparationValue["invocation"]!, "locale": preparationValue["locale"]!,
        "observations": [
            ["kind": "candidateOccupancy", "logicalPaths": [], "observationID": required[0]["id"]!, "orderedSetHash": sha256(emptyPathsData), "status": "present"],
            ["byteStreamID": "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb", "kind": "frozenTemplate", "length": expectedBytes, "observationID": required[1]["id"]!, "sha256": inputHash, "status": "present"],
        ],
        "operation": preparationValue["operation"]!, "payloads": preparationValue["payloads"]!, "pins": preparationValue["pins"]!,
        "preparationRevision": 1, "preset": preparationValue["preset"]!, "requestID": preparationValue["requestID"]!,
        "session": ["inputOrdering": "observation-list-then-sequence", "maximumAggregateObservationBytes": 268_435_456, "maximumChunkBytes": maximumChunkBytes, "singleFinalize": true, "singleSeal": true],
        "snapshotHash": requirements["snapshotHash"]!, "timezone": preparationValue["timezone"]!,
    ]
    let materializationData = try canonicalJSON(materialization)

    // Each benchmark invocation is a fresh process. The kernel's lifetime RSS
    // peak cannot miss a transient allocation when a hosted runner deschedules
    // us. Setup allocations are included, making this conservative for the
    // measured session rather than relying on a wall-clock sampling deadline.
    let baselineFootprint = memoryFootprint().currentBytes
    let baseline = residentMemory().currentBytes
    let startCPU = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
    let start = DispatchTime.now().uptimeNanoseconds
    failureStage = "startSession"
    let session = try coreStartMaterialization(controlJson: materializationData)
    var ingress: [[String: Any]] = []
    failureStage = "pushObservation"
    for sequence in 0..<((inputData.count + maximumChunkBytes - 1) / maximumChunkBytes) {
        let lower = sequence * maximumChunkBytes
        let upper = min(inputData.count, lower + maximumChunkBytes)
        let chunk = inputData.subdata(in: lower..<upper)
        try session.pushObservation(streamId: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb", sequence: UInt32(sequence), bytes: chunk, eof: upper == inputData.count)
        ingress.append(["sequence": sequence, "bytes": chunk.count, "sha256": sha256(chunk)])
    }
    failureStage = "seal"
    let descriptors = try session.seal()
    guard descriptors.artifacts.count == 1 else { throw NSError(domain: "VoxboardM2MaterializationEvidence", code: 3) }
    let descriptor = descriptors.artifacts[0]
    var output = Data()
    var drain: [[String: Any]] = []
    var sequence: UInt32 = 0
    failureStage = "drain"
    while true {
        let chunk = try session.drain(artifactId: descriptor.artifactId, sequence: sequence, maximumBytes: UInt64(maximumChunkBytes))
        output.append(chunk.bytes)
        drain.append(["sequence": Int(sequence), "bytes": chunk.bytes.count, "sha256": chunk.chunkSha256])
        if chunk.eof { break }
        sequence += 1
    }
    let drained = try canonicalJSON([
        "artifacts": [["artifactID": descriptor.artifactId, "length": descriptor.length, "resultSHA256": descriptor.resultSha256, "streamID": descriptor.streamId]],
        "kind": "drainedArtifactHashes", "requestID": descriptors.requestId,
    ])
    failureStage = "finalize"
    _ = try session.finalize(drainedHashesJson: drained)
    let memory = residentMemory()
    let duration = max(1, DispatchTime.now().uptimeNanoseconds - start)
    let cpuDuration = max(1, clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - startCPU)
    let peakFootprint = memoryFootprint().lifetimePeakBytes
    let samples: [[String: Any]] = [
        ["elapsedNanoseconds": UInt64(0), "residentBytes": baseline],
        ["elapsedNanoseconds": duration, "residentBytes": memory.currentBytes],
    ]
    failureStage = "writeEvidence"
    try output.write(to: outputURL, options: .atomic)
    let peak = memory.lifetimePeakBytes
    let report: [String: Any] = [
        // For check-materialization-limits.py; the governed receipts do not use these.
        "loadIndependent": [
            "additionalFootprintBytes": peakFootprint > baselineFootprint ? peakFootprint - baselineFootprint : 0,
            "cpuNanoseconds": cpuDuration,
        ],
        "drainChunks": drain,
        "durationNanoseconds": duration,
        "ingressChunks": ingress,
        "outputBytes": output.count,
        "outputSha256": sha256(output),
        "rss": [
            "additionalBytes": peak > baseline ? peak - baseline : 0,
            "baselineBytes": baseline,
            "baselineDefinition": "resident bytes immediately before opening the measured production session",
            "method": "macosMachTaskResidentSizeHighWater",
            "kernelPeakBytes": memory.lifetimePeakBytes,
            "peakDefinition": "process lifetime resident-memory high-water mark; conservative for the measured session",
            "peakBytes": peak,
            "samples": samples,
        ],
        "verifiedDrain": ["descriptorOutputBytes": descriptor.length, "descriptorOutputSha256": descriptor.resultSha256, "terminalState": "completed"],
    ]
    try canonicalJSON(report).write(to: reportURL, options: .atomic)
}

do {
    try main()
} catch let error as VoxCoreError {
    fputs("M2 materialization host failed at privacy-safe stage: \(failureStage), code: \(String(describing: error))\n", stderr)
    exit(1)
} catch {
    fputs("M2 materialization host failed at privacy-safe stage: \(failureStage)\n", stderr)
    exit(1)
}
