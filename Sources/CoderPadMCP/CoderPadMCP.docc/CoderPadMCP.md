# ``CoderPadMCP``

Embed CoderPad tools, prompts, and resources in a Model Context Protocol server.

## Overview

Create one or more ``MCPAccount`` values, collect them in an ``MCPAccountSet``, and initialize ``CoderPadProvider``.
Use `register(on:)` to register the catalog on an SDK server.
For a tools-only host, use `registerTools(on:)`.
The host controls credential storage, server identity, and transport.

Read tools are always available.
Write tools are advertised and accepted only when the account set enables writes.
CoderPad Screen tools appear only when at least one account has Screen credentials.

```swift
let accounts = try MCPAccountSet(
    accounts: [
        try MCPAccount(
            name: "Acme",
            apiKey: apiKey,
            baseURL: URL(string: "https://app.coderpad.io")!,
            screenAPIKey: nil,
            screenRegion: "us"
        )
    ],
    defaultName: "Acme",
    allowWrites: false
)

let provider = CoderPadProvider(accountSet: accounts)
let server = Server(name: "CoderPad", version: coderPadMCPVersion)
try await provider.register(on: server)
```

## Topics

### Provider

- ``CoderPadProvider``
- ``coderPadMCPVersion``

### Accounts and configuration

- ``MCPAccount``
- ``MCPAccountSet``
- ``MCPConfigError``
- ``MCPConfigLoadError``
- ``configurationFailureMessage(_:)``
- ``makeAccountSet(config:environment:)``
- ``loadConfigObject(environment:homeDirectory:)``

### Prompts and resources

- ``interviewPrompts``
- ``renderPrompt(name:arguments:)``
- ``staticResources(for:)``
- ``resourceTemplates(for:)``
- ``parseResourceURI(_:)``
