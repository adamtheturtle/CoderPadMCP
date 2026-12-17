import CoderPadToolCore
import Foundation
import MCP

func reviewTool(_ operation: ReviewOperation, arguments: [String: Value], account: MCPAccount,
                cache: CoderPadMCPCache?) async throws -> CallTool.Result
{
    let keys = operation.required + operation.optional
    if let error = unknownArgumentError(arguments, allowed: Set(keys + [mcpAccountArgument])) {
        return errorResult(error)
    }
    var fields: [String: String] = [:]
    for key in keys {
        guard let value = arguments[key] else {
            if operation.required.contains(key) { return errorResult("Missing \(key).") }
            continue
        }
        switch key {
        case "test", "campaign", "environment", "page", "per_page":
            guard let id = strictIntArgument(arguments, key), id > 0 else { return errorResult("Invalid \(key).") }
            fields[key] = String(id)
        case "payload", "dry_run": continue
        case "include_verbose_events":
            guard case let .bool(flag) = value else { return errorResult("Expected a boolean.") }
            fields[key] = String(flag)
        default:
            guard case let .string(text) = value, !text.isEmpty, text.utf8.count <= 4096 else {
                return errorResult("Invalid \(key).")
            }
            fields[key] = text
        }
    }
    if let pad = fields["pad"], validatedPadID(pad) != pad { return errorResult("Invalid pad.") }
    if let id = fields["question"], UUID(uuidString: id) == nil { return errorResult("Invalid question UUID.") }
    if operation.writes {
        return try await reviewWrite(arguments, fields: fields, account: account, cache: cache)
    }
    return try await reviewRead(operation.name, fields: fields, account: account)
}

private func reviewRead(_ name: String, fields: [String: String], account: MCPAccount) async throws -> CallTool.Result {
    let path: String
    switch name {
    case "list_pad_artifacts": path = "/api/pads/\(fields["pad", default: ""])/artifacts"
    case "get_environment_file": path = "/api/pad_environments/\(fields["environment", default: ""])/file"
    case "list_content_items": path = "/api/content_items"
    case "get_content_vocabulary": path = "/api/content_items/vocabulary"
    case "list_organization_pads": path = "/api/organization/pads"
    case "list_organization_questions": path = "/api/organization/questions"
    case "list_organization_users": path = "/api/organization/users"
    case "list_pad_feedback": path = "/api/organization/pad_feedbacks"
    case "screen_campaign_insights": path = "/campaigns/\(fields["campaign", default: ""])/insights"
    case "screen_campaign_automation": path = "/campaigns/\(fields["campaign", default: ""])/automation"
    case "screen_playback_events":
        path = "/tests/\(fields["test", default: ""])/questions/\(fields["question", default: ""])/playback-events"
    default: return errorResult("Unknown operation.")
    }
    let query = fields.keys.sorted().filter {
        !["pad", "artifact", "environment", "test", "campaign", "question"].contains($0)
    }.map { URLQueryItem(name: $0, value: fields[$0]) }
    if name.hasPrefix("screen_") { return try await toolResult(screenGet(path, account: account, query: query)) }
    let response = try await apiGet(path, account: account, query: query)
    guard response.ok else { return toolResult(response) }
    if response.status == 202 { return jsonResult(["status": "preparing"]) }
    if name == "get_environment_file" { return jsonResult(["contents": response.body]) }
    guard name == "list_pad_artifacts" else { return toolResult(response) }
    guard let index = try? JSONSerialization.jsonObject(with: response.data) as? [String: Any],
          let items = index["artifacts"] as? [[String: Any]] else { return errorResult("Invalid artifact index.") }
    if let selected = fields["artifact"] {
        guard let item = items.first(where: { $0["name"] as? String == selected }) else { return errorResult("Unknown artifact.") }
        return jsonResult(item)
    }
    return jsonResult(["artifacts": items.map { $0.filter { $0.key != "signed_url" } }])
}

private func reviewWrite(_ arguments: [String: Value], fields: [String: String], account: MCPAccount,
                         cache: CoderPadMCPCache?) async throws -> CallTool.Result
{
    guard case let .object(payload)? = arguments["payload"],
          let data = try? JSONEncoder().encode(Value.object(payload)), data.count <= maxMCPWriteBodyBytes,
          let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else {
        return errorResult("Expected a bounded JSON payload.")
    }
    let preview = strictDryRunArgument(arguments) == .value(true)
    if let campaign = fields["campaign"] {
        guard case let .bool(enabled)? = payload["enabled"], Set(payload.keys).isSubset(of: ["rules", "enabled"]),
              !enabled || body["rules"] is [[String: Any]] else { return errorResult("Invalid automation configuration.") }
        let path = "/campaigns/\(campaign)/automation"
        if preview { return dryRunResult(method: "PUT", path: "/assessment/api/v1.1" + path, body: body) }
        return try await toolResult(screenSend("PUT", path: path, account: account, data: data, contentType: "application/json"))
    }
    guard let pad = fields["pad"], let id = body["question_id"] as? String, !id.isEmpty,
          let language = body["language"] as? String, !language.isEmpty,
          body["contents"] == nil || body["file_contents"] == nil,
          (body["file_contents"] as? [Any] ?? []).count <= 400 else { return errorResult("Invalid external question.") }
    let path = "/api/pads/\(pad)/add_question"
    if preview { return dryRunResult(method: "POST", path: path, body: body) }
    let response = try await apiSend("POST", path, account: account, body: body)
    guard response.ok else { return toolResult(response) }
    await cache?.invalidate(.pads, account.id)
    return jsonResult(["status": "created", "pad": pad])
}
