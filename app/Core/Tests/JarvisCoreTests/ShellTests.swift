import Foundation
import Testing
import JarvisCore

@Test func bigOutputDoesNotHang() async throws {
    let r = try await Shell.run(URL(filePath: "/usr/bin/head"), ["-c", "5000000", "/dev/zero"])
    #expect(r.out.count == 5_000_000)
}
@Test func slowProgramsAreStopped() async {
    await #expect(throws: ShellError.timedOut) { try await Shell.run(URL(filePath: "/bin/sleep"), ["20"], timeout: .seconds(1)) }
}
@Test func secretsAreNotPassedOn() async throws {
    setenv("HF_TOKEN", "x", 1); setenv("REGISTRY_URL", "x", 1)
    let r = try await Shell.run(URL(filePath: "/usr/bin/env"), [])
    let names = Set(String(decoding: r.out, as: UTF8.self).split(separator: "\n").compactMap { $0.split(separator: "=").first.map(String.init) })
    #expect(names.isSubset(of: ["HOME", "USER", "PATH", "TMPDIR", "LANG", "__CF_USER_TEXT_ENCODING"]))
}
@Test func bigInputComesBack() async throws {
    let input = Data(repeating: 65, count: 3_000_000)
    let r = try await Shell.run(URL(filePath: "/bin/cat"), [], input: input)
    #expect(r.out == input && r.code == 0)
}
@Test func errorsAndExitCodesAreKept() async throws {
    let r = try await Shell.run(URL(filePath: "/bin/sh"), ["-c", "pwd; echo no >&2; exit 3"], in: "/usr")
    #expect(r.out == Data("/usr\n".utf8) && r.err == Data("no\n".utf8) && r.code == 3)
}
@Test func missingProgramIsNotFound() async {
    await #expect(throws: ShellError.notFound) { try await Shell.run(URL(filePath: "/no/such/program"), []) }
}
@Test func aBackgroundChildDoesNotHoldUsUp() async throws {
    let start = ContinuousClock.now
    let r = try await Shell.run(URL(filePath: "/bin/sh"), ["-c", "sleep 5 & echo done"])
    #expect(r.out == Data("done\n".utf8))
    #expect(ContinuousClock.now - start < .seconds(3))
}
@Test func claudeIsFoundInTheHomeFolder() throws {
    let home = FileManager.default.temporaryDirectory.appending(path: "jarvis-home-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    let bin = home.appending(path: ".local/bin")
    try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    // With nothing in the made-up home, only the two shared places are left.
    let shared = ["/usr/local/bin/claude", "/opt/homebrew/bin/claude"]
    #expect(Shell.findClaude(home: home).map { shared.contains($0.path) } ?? true)
    let claude = bin.appending(path: "claude")
    try Data("#!/bin/sh\n".utf8).write(to: claude)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
    #expect(Shell.findClaude(home: home)?.path == claude.path)
}
