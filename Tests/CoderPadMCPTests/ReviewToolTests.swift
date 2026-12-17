@testable import CoderPadMCP
import CoderPadToolCore
import Foundation
import MCP
import Testing

@Test func `review tool discovery`() {
    let reads = coderPadToolDescriptors(screenEnabled: false, writesEnabled: false)
        .compactMap { $0["name"] as? String }
    let all = coderPadToolDescriptors(screenEnabled: true, writesEnabled: true)
        .compactMap { $0["name"] as? String }
    for operation in ReviewOperation.all {
        #expect(all.contains(operation.name))
        #expect(reads.contains(operation.name) == (!operation.writes && !operation.name.hasPrefix("screen_")))
    }
}

@Test func `review tool boundaries`() async throws {
    let url = try #require(URL(string: "https://app.coderpad.io"))
    let primary = try MCPAccount(id: "main", name: "Main", apiKey: "test", baseURL: url,
                                 screenAPIKey: "screen", screenRegion: "us", allowWrites: false)
    let other = try MCPAccount(id: "other", name: "Other", apiKey: "test2", baseURL: url,
                               screenAPIKey: "screen2", screenRegion: "us", allowWrites: true)
    let provider = try CoderPadProvider(accountSet: MCPAccountSet(accounts: [primary, other],
                                                                  defaultName: primary.id, allowWrites: true))
    let preview: [String: Value] = ["account": .string("other"), "dry_run": .bool(true)]
    let external = preview.merging(["pad": .string("demo"),
                                    "payload": .object(["question_id": .string("q"), "language": .string("python")])]) { $1 }
    let automation = preview.merging(["campaign": .int(7), "payload": .object(["enabled": .bool(false)])]) { $1 }
    for (name, arguments) in [("add_external_question", external), ("screen_set_campaign_automation", automation)] {
        var denied = arguments
        denied["account"] = .string("main")
        let rejected = try await provider.callTool(name, arguments: denied)
        #expect(rejected.isError == true)
        let result = try await provider.callTool(name, arguments: arguments)
        #expect(result.isError != true)
    }
    let invalid = try await provider.callTool("screen_playback_events", arguments: ["test": .int(1), "question": .string("bad")])
    #expect(invalid.isError == true)
}

@Test func `artifact links require selection`() async throws {
    let url = try #require(URL(string: "https://app.coderpad.io"))
    let account = try MCPAccount(id: "main", name: "Main", apiKey: "test", baseURL: url,
                                 screenAPIKey: nil, screenRegion: "us", allowWrites: false)
    let loader: InterviewRequest = { method, path, selected, _, _, limit in
        #expect(method == "GET")
        #expect(path == "/api/pads/example/artifacts")
        #expect(selected.id == "main")
        #expect(limit > 0)
        return APIResponse(status: 200, body: #"{"artifacts":[{"name":"file","signed_url":"https://example.org/private"}]}"#)
    }
    let accounts = try MCPAccountSet(accounts: [account], defaultName: account.id, allowWrites: false)
    let provider = CoderPadProvider(accountSet: accounts, interviewRequest: loader)
    let args: [String: Value] = ["pad": .string("example")]
    let listing = try await provider.callTool("list_pad_artifacts", arguments: args)
    let selection = try await provider.callTool("list_pad_artifacts", arguments: args.merging(["artifact": .string("file")]) { $1 })
    guard case let .text(summary, _, _) = listing.content.first,
          case let .text(detail, _, _) = selection.content.first
    else {
        Issue.record("Artifact responses must be text")
        return
    }
    #expect(summary.contains("file"))
    #expect(!summary.contains("private"))
    #expect(detail.contains("private"))
}
