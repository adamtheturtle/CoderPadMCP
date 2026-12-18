import MCP
import MCPKit

public extension CoderPadProvider {
    /// Register only the tools enabled for the configured accounts.
    func registerTools(on server: Server) async {
        for tool in tools {
            await server.addTool(tool) { arguments, _ in
                try await callTool(tool.name, arguments: arguments)
            }
        }
    }

    /// Register tools, prompts and resources before starting the server.
    func register(on server: Server) async throws {
        await registerTools(on: server)
        for prompt in interviewPrompts {
            await server.addPrompt(prompt) { arguments, _ in
                do {
                    return try renderPrompt(name: prompt.name, arguments: arguments)
                } catch let PromptError.unknownPrompt(name) {
                    throw MCPError.invalidParams("Unknown prompt: \(name)")
                } catch let PromptError.missingArgument(name) {
                    throw MCPError.invalidParams("Missing required argument: \(name)")
                } catch let PromptError.invalidArgument(name, reason) {
                    throw MCPError.invalidParams("Invalid argument \(name): \(reason)")
                }
            }
        }
        for resource in staticResources(for: accountSet) {
            await server.addResource(resource) { _ in
                try await readResource(resource.uri)
            }
        }
        for template in resourceTemplates(for: accountSet) {
            try await server.addResourceTemplate(template) { uri, _, _ in
                try await readResource(uri)
            }
        }
    }
}
