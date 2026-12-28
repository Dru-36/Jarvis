import Foundation
import Synchronization

public enum FreePart: Equatable, Sendable { case by(FreeModel), sentence(String) }

/// How one model stands, for "What tools do you have?" and the menu.
public struct FreeState: Equatable, Sendable {
    public var model: FreeModel
    public var until: Date?         // skipped until then
    public var today: Bool          // because its day is used up
    public var badKey: Bool
    public var count: Int           // answers it gave today
    public var left: Int?           // as the service last said, today
    public init(model: FreeModel, until: Date? = nil, today: Bool = false, badKey: Bool = false, count: Int = 0, left: Int? = nil) {
        (self.model, self.until, self.today, self.badKey, self.count, self.left) = (model, until, today, badKey, count, left)
    }
}

/// Asks the free models one after the other until one answers, and remembers who has nothing left and until when.
/// Its file holds counts and times, never a question or an answer.
public actor FreeModels {
    typealias Asking = @Sendable (FreeModel, _ key: String, _ question: String, [Exchange], _ address: String?) -> AsyncThrowingStream<FreeAnswer.Part, Error>
    private struct Entry: Codable { var until: Date?; var today = false; var day = ""; var count = 0; var left: Int? }

    private let file: URL?
    private let now: @Sendable () -> Date
    private let ask: Asking
    private let first: Duration, search: Duration       // for one model's first sentence, and for all of the looking
    private var entries: [String: Entry]
    private var badKeys: Set<FreeService> = []

    public init(file: URL?) {
        self.init(file: file, first: .seconds(4), search: .seconds(10), now: { Date() }) { FreeAnswer($0, key: $1, address: $4).answer($2, earlier: $3) }
    }
    init(file: URL?, first: Duration, search: Duration, now: @escaping @Sendable () -> Date, ask: @escaping Asking) {
        (self.file, self.first, self.search, self.now, self.ask) = (file, first, search, now, ask)
        entries = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    /// `only`: the service that the owner named. `services`: those switched on. `key` may take long, as macOS may ask the owner first.
    public nonisolated func answer(_ question: String, earlier: [Exchange], only: FreeService? = nil, strong: Bool = false, address: String?, services: [FreeService],
                                   key: @escaping @Sendable (FreeService) async -> String?) -> AsyncThrowingStream<FreePart, Error> {
        let (stream, out) = AsyncThrowingStream<FreePart, Error>.makeStream()
        let task = Task {
            do {
                try await look(question, earlier, only, strong, address, services, key, out)
                out.finish()
            } catch { out.finish(throwing: error) }
        }
        out.onTermination = { _ in task.cancel() }
        return stream
    }

    /// A new key deserves a new chance.
    public func renewed(_ service: FreeService) {
        badKeys.remove(service)
        for model in FreeModel.allCases where model.service == service { entries[model.rawValue]?.until = nil; entries[model.rawValue]?.today = false }
        save()
    }

    public func states(_ services: [FreeService]) -> [FreeState] {
        FreeModel.allCases.filter { services.contains($0.service) }.map { model in
            let e = entries[model.rawValue] ?? Entry(), until = e.until.flatMap { $0 > now() ? $0 : nil }, fresh = e.day == day
            return FreeState(model: model, until: until, today: until != nil && e.today, badKey: badKeys.contains(model.service), count: fresh ? e.count : 0, left: fresh ? e.left : nil)
        }
    }

    private func look(_ question: String, _ earlier: [Exchange], _ only: FreeService?, _ strong: Bool, _ address: String?, _ services: [FreeService],
                      _ key: @Sendable (FreeService) async -> String?, _ out: AsyncThrowingStream<FreePart, Error>.Continuation) async throws {
        let list = (strong && only == .gemini ? [.geminiStrong] : []) + FreeModel.usual.filter { services.contains($0.service) && (only == nil || only == $0.service) }
        var budget = search, keys: [FreeService: String] = [:], locked: Set<FreeService> = [], allToday = !list.isEmpty
        for model in list {
            let service = model.service, entry = entries[model.rawValue] ?? Entry()
            if let until = entry.until, until > now() { if !entry.today { allToday = false }; continue }
            if badKeys.contains(service) || locked.contains(service) { allToday = false; continue }
            guard budget > .zero else { allToday = false; break }
            if keys[service] == nil { keys[service] = await key(service) }
            guard let secret = keys[service] else { locked.insert(service); allToday = false; continue }
            try Task.checkCancellation()

            let start = ContinuousClock.now
            let end = await one(ask(model, secret, question, earlier, address), model, within: min(first, budget), out)
            budget -= start.duration(to: .now)
            try Task.checkCancellation()
            switch end {
            case nil:
                note(model) { $0.until = nil; $0.today = false; $0.count += 1 }
                return
            case .usedUp(let until, let today)?:
                // Refused again although its day had begun anew: the service is late, so look every hour.
                let late = today && entry.today && entry.until != nil
                note(model) { $0.until = late ? min(until, now().addingTimeInterval(3600)) : until; $0.today = today }
                if !today { allToday = false }
            case .badKey?: badKeys.insert(service); allToday = false
            case .unreachable?: rest(model); allToday = false
            case .brokeOff?: rest(model); throw FreeError.brokeOff
            case .offline?, .refused?, .noneLeft?: throw end!
            }
        }
        throw FreeError.noneLeft(today: allToday)
    }

    private func rest(_ model: FreeModel) { note(model) { $0.until = now().addingTimeInterval(300); $0.today = false } }

    /// Passes one model's answer on. Nil when all of it came.
    private func one(_ parts: AsyncThrowingStream<FreeAnswer.Part, Error>, _ model: FreeModel, within limit: Duration, _ out: AsyncThrowingStream<FreePart, Error>.Continuation) async -> FreeError? {
        enum Stage { case waiting, begun, late }
        final class Shared: Sendable { let stage = Mutex(Stage.waiting), left = Mutex<Int?>(nil) }
        let shared = Shared()
        let pump = Task { () -> FreeError? in
            var begun = false
            do {
                for try await part in parts {
                    switch part {
                    case .left(let n): shared.left.withLock { $0 = n }
                    case .sentence(let text):
                        if !begun {
                            begun = shared.stage.withLock { if $0 == .late { return false }; $0 = .begun; return true }
                            guard begun else { return .unreachable }
                            out.yield(.by(model))
                        }
                        out.yield(.sentence(text))
                    }
                }
                return begun ? nil : .unreachable
            } catch { return begun ? .brokeOff : error as? FreeError ?? .unreachable }
        }
        let timer = Task {
            try? await Task.sleep(for: limit)
            if !Task.isCancelled, shared.stage.withLock({ if $0 == .waiting { $0 = .late }; return $0 == .late }) { pump.cancel() }
        }
        let end = await withTaskCancellationHandler { await pump.value } onCancel: { pump.cancel() }
        timer.cancel()
        if let left = shared.left.withLock({ $0 }) { note(model) { $0.left = left } }
        return end
    }

    private var day: String { now().formatted(.iso8601.year().month().day()) }
    private func note(_ model: FreeModel, _ change: (inout Entry) -> Void) {
        var entry = entries[model.rawValue] ?? Entry()
        if entry.day != day { (entry.day, entry.count, entry.left) = (day, 0, nil) }
        change(&entry)
        entries[model.rawValue] = entry
        save()
    }
    private func save() {
        guard let file, let data = try? JSONEncoder().encode(entries) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

extension FreeService {
    /// What the owner pasted, or nil when it can't be a key.
    public func tidy(_ raw: String) -> String? { FreeAnswer.tidy(raw, self) }
}
extension FreeState { public var service: FreeService { model.service } }
