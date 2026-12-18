import CoderPadKit
import Foundation
import MCP

private struct SavedScreenQuestion: Decodable {
    let id: UUID
}

func screenSaveQuestion(_ arguments: [String: Value]?, account: MCPAccount, update: Bool) async throws -> CallTool.Result {
    guard account.screenEnabled else { return .error("CoderPad Screen is not configured for this account.") }
    var allowed: Set<String> = [mcpAccountArgument, "payload", "dry_run"]
    if update {
        allowed.insert("question")
    }
    if let error = unknownArgumentError(arguments, allowed: allowed) {
        return .error(error)
    }
    let id = stringArgument(arguments, "question").flatMap(UUID.init(uuidString:))
    if update, id == nil {
        return .error("question must be a UUID.")
    }
    guard let payload = arguments?["payload"] else { return missingArgument("payload") }
    let body: [String: Any]
    do {
        var budget = 256
        guard let object = try screenWriteValue(payload, schema: screenQuestionWriteSchema,
                                                path: "payload", budget: &budget) as? [String: Any]
        else {
            return .error("Question encoding failed.")
        }
        try validateScreenQuestionSave(object, update: update)
        body = object
    } catch {
        return .error(error.message)
    }
    guard let data = try? JSONSerialization.data(withJSONObject: body), data.count <= maxMCPWriteBodyBytes else {
        return .error("The Screen write body exceeds its byte limit.")
    }
    let path = "/questions" + (id.map { "/" + $0.uuidString.lowercased() } ?? "")
    let method = update ? "PUT" : "POST"
    if strictDryRunArgument(arguments) == .value(true) {
        return dryRunResult(method: method, path: "/assessment/api/v1.1" + path, body: body)
    }
    let response = try await screenSend(method, path: path, account: account, data: data, contentType: "application/json")
    guard response.ok, apiErrorEnvelopeMessage(in: response.data) == nil else { return toolResult(response) }
    guard let saved = try? JSONDecoder().decode(SavedScreenQuestion.self, from: response.data),
          let object = try? JSONSerialization.jsonObject(with: response.data) as? [String: Any]
    else {
        return .error("Screen question saving returned no usable UUID question details.")
    }
    if update, saved.id != id {
        return .error("Screen question saving returned a different question UUID.")
    }
    return jsonResult(["question": object, "location": response.location.map { $0 as Any } ?? NSNull(), "status": response.status])
}

func screenUpload(_ arguments: [String: Value]?, account: MCPAccount, logo: Bool) async throws -> CallTool.Result {
    guard account.screenEnabled else { return .error("CoderPad Screen is not configured for this account.") }
    let field = logo ? "logo_uri" : "archive_uri"
    if let error = unknownArgumentError(arguments, allowed: [mcpAccountArgument, field, "dry_run"]) {
        return .error(error)
    }
    guard case let .string(uri)? = arguments?[field], !uri.isEmpty, uri.utf8.count <= 4096,
          URL(string: uri)?.scheme != nil else { return .error("The input must be an explicit bounded resource URI.") }
    let archive: Data
    do {
        archive = try await ProviderRequestContext.archiveInput(uri, 52_428_800)
        try Task.checkCancellation()
    } catch is CancellationError {
        throw CancellationError()
    } catch {
        try Task.checkCancellation()
        return .error("The selected resource could not be read within the 52,428,800 byte limit.")
    }
    guard archive.count <= ScreenClient.maximumTemporaryFileBytes, let media = uploadType(archive, logo: logo) else {
        return .error(logo ? "Select a PNG, JPEG or GIF logo." : "Select a gzip archive within the 52,428,800 byte limit.")
    }
    if strictDryRunArgument(arguments) == .value(true) {
        return jsonResult([
            "dry_run": true, "method": "POST", "path": "/assessment/api/v1.1/temporary-file",
            field: uri, "headers": ["Content-Type": media.rawValue, "Content-Length": String(archive.count)],
        ])
    }
    let response = try await screenSend("POST", path: "/temporary-file", account: account, data: archive,
                                        contentType: media.rawValue)
    if response.ok {
        guard let object = try? JSONSerialization.jsonObject(with: response.data) as? [String: Any],
              let id = object["id"] as? String, UUID(uuidString: id) != nil
        else {
            return .error("Screen upload returned no usable temporary file UUID.")
        }
    }
    return toolResult(response)
}

private func uploadType(_ data: Data, logo: Bool) -> ScreenUploadType? {
    if !logo { return data.starts(with: [0x1F, 0x8B]) ? .gzip : nil }
    if data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) { return .png }
    if data.starts(with: [255, 216, 255]) { return .jpeg }
    if data.starts(with: "GIF87a".utf8) || data.starts(with: "GIF89a".utf8) { return .gif }
    return nil
}
