//
//  ToolCatalog.swift
//  CoderPadToolCore
//
//  The single source of truth for the CoderPad MCP tool catalog (#521): tool names,
//  descriptions, input schemas, gating, and write annotations, expressed as plumbing-
//  neutral JSON ([String: Any]) so both servers build their own tool objects from it.
//  Both the in-app `--mcp` server and the standalone `coderpad-mcp` CLI convert each
//  descriptor to an `MCP.Tool` through MCPKit's shared `mcpTools(from:)` bridge.
//  Defining a tool here means it appears, identically, on both servers.
//
//  Every account-scoped tool carries an optional `account` argument (the servers can act
//  as several accounts) resolved by stable id (preferred) or unique display name against
//  list_accounts.
//

import Foundation

// MARK: - Schema builders

/// A tool descriptor: `{ name, description, inputSchema: { type, properties, required? },
/// annotations? }` — the shape both servers expect.
public func mcpToolDescriptor(
    _ name: String,
    _ description: String,
    properties: [String: [String: Any]] = [:],
    required: [String] = [],
    schemaExtras: [String: Any] = [:],
    annotations: [String: Any] = [:],
) -> [String: Any] {
    var schema: [String: Any] = [
        "type": "object",
        "properties": properties,
        "additionalProperties": false,
    ]
    if !required.isEmpty {
        schema["required"] = required
    }
    for (key, value) in schemaExtras {
        schema[key] = value
    }
    var descriptor: [String: Any] = ["name": name, "description": description, "inputSchema": schema]
    if !annotations.isEmpty {
        descriptor["annotations"] = annotations
    }
    return descriptor
}

public func mcpStringSchema(
    _ description: String,
    minLength: Int? = nil,
    maxLength: Int? = nil,
    allowedValues: [String]? = nil,
) -> [String: Any] {
    var schema: [String: Any] = ["type": "string", "description": description]
    if let minLength {
        schema["minLength"] = minLength
    }
    if let maxLength {
        schema["maxLength"] = maxLength
    }
    if let allowedValues {
        schema["enum"] = allowedValues
    }
    return schema
}

public func mcpIntSchema(
    _ description: String,
    minimum: Int? = nil,
    maximum: Int? = nil,
) -> [String: Any] {
    var schema: [String: Any] = ["type": "integer", "description": description]
    if let minimum {
        schema["minimum"] = minimum
    }
    if let maximum {
        schema["maximum"] = maximum
    }
    return schema
}

public func mcpBoolSchema(_ description: String) -> [String: Any] {
    ["type": "boolean", "description": description]
}

/// The name of the optional account-selector argument shared by every account-scoped tool.
public let mcpAccountArgument = "account"

/// Schema for the `account` argument: which configured account to target.
/// Prefer the stable `id` from `list_accounts`; a display name works only when unique (#140).
public nonisolated(unsafe) let mcpAccountSchema: [String: Any] =
    mcpStringSchema(
        "Which account to use. Prefer the stable id from list_accounts; a display name works "
            + "only when it uniquely identifies one account. Defaults to the default account when omitted.",
        maxLength: maxAccountSelectorCharacters,
    )

/// Description for a created_at date-range bound argument, shared by the pad and question
/// filter schemas.
public func mcpDateBoundDescription(bound: String) -> String {
    "Only records created \(bound) this date. Accepts a month (\"2026-03\"), a date "
        + "(\"2026-03-01\"), or a full ISO8601 timestamp; inclusive at the given granularity."
}

/// Adds the `account` selector to a property set.
func withAccount(_ properties: [String: [String: Any]] = [:]) -> [String: [String: Any]] {
    properties.merging([mcpAccountArgument: mcpAccountSchema]) { _, new in new }
}

/// Marks `account` required on a descriptor (used when the default cannot invoke a gated tool).
public func requiringAccountArgument(_ descriptor: [String: Any]) -> [String: Any] {
    var updated = descriptor
    guard var schema = updated["inputSchema"] as? [String: Any] else { return descriptor }

    var required = schema["required"] as? [String] ?? []
    if !required.contains(mcpAccountArgument) {
        required.append(mcpAccountArgument)
    }
    schema["required"] = required
    updated["inputSchema"] = schema
    return updated
}

private nonisolated(unsafe) let padFilterProperties: [String: [String: Any]] =
    [
        "owner": mcpStringSchema("Only pads whose owner_email matches this, case-insensitively."),
        "state": mcpStringSchema(
            "Only pads in this state (e.g. \"active\", \"ended\", \"pending\"). API synonyms "
                + "are folded in, so \"active\" also matches pads the API reports as \"started\".",
        ),
        "language": mcpStringSchema("Only pads in this exact language code (e.g. \"python3\", \"javascript\")."),
        "created_after": mcpStringSchema(mcpDateBoundDescription(bound: "on or after")),
        "created_before": mcpStringSchema(mcpDateBoundDescription(bound: "on or before")),
    ]

private nonisolated(unsafe) let questionFilterProperties: [String: [String: Any]] =
    [
        "owner": mcpStringSchema("Only questions whose owner_email matches this, case-insensitively."),
        "author": mcpStringSchema("Only questions whose author_name matches this, case-insensitively."),
        "language": mcpStringSchema("Only questions in this exact language code (e.g. \"python3\", \"javascript\")."),
        "type": mcpStringSchema("Only questions of this pad_type (e.g. \"sandbox\", \"take_home\")."),
        "created_after": mcpStringSchema(mcpDateBoundDescription(bound: "on or after")),
        "created_before": mcpStringSchema(mcpDateBoundDescription(bound: "on or before")),
    ].merging(questionSearchProperties) { _, new in new }

private nonisolated(unsafe) let pagingProperties: [String: [String: Any]] =
    [
        "page": mcpIntSchema("1-based page number.", minimum: 1),
        "sort": mcpStringSchema(
            "Sort field for the Interview list API: created_at or updated_at, optionally "
                + "followed by ,asc or ,desc (for example \"created_at,desc\"). A bare field "
                + "uses the API's descending default.",
        ),
    ]

/// Standard MCP annotations for a write tool: not read-only; touches an external system
/// (open-world); `destructiveHint` set for edits that overwrite existing content so
/// clients can warn more strongly than for a plain create.
func writeAnnotations(title: String, destructive: Bool) -> [String: Any] {
    ["title": title, "readOnlyHint": false, "destructiveHint": destructive, "openWorldHint": true]
}

// MARK: - Catalog

/// The always-available read tools.
public nonisolated(unsafe) let coderPadReadToolDescriptors: [[String: Any]] =
    ReviewOperation.all.filter { !$0.writes && !$0.name.hasPrefix("screen_") }.map(\.descriptor) +
    [
        mcpToolDescriptor(
            "list_accounts",
            "List the CoderPad accounts this server can act as (stable id, name, base URL, and which is "
                + "the default). No API keys are returned. Prefer an account's stable id with the "
                + "`account` argument on any other tool; a display name works only when it uniquely "
                + "identifies one account.",
        ),
        mcpToolDescriptor(
            "whoami",
            "Report the configured account label and API-derived Interview key owner and organization. "
                + "Includes Screen recruiter, organization and teams when configured. API keys are never returned. "
                + "Display names and analytics identifiers do not establish email addresses or organization roles.",
            properties: withAccount(),
        ),
        mcpToolDescriptor(
            "list_languages", "List available language and project environments. Inspect these before creating a pad.",
            properties: withAccount(),
        ),
        mcpToolDescriptor(
            "get_language", "Get starter code and environment context for a language key or project-template slug.",
            properties: withAccount([
                "language": mcpStringSchema("Environment identifier, for example multifile_python.", minLength: 1, maxLength: 100),
            ]),
            required: ["language"],
        ),
        mcpToolDescriptor(
            "list_pads",
            "List the account's pads (most recent first). Optional page and sort.",
            properties: withAccount(pagingProperties),
        ),
        mcpToolDescriptor(
            "get_pad",
            "Get a single pad by its slug/id.",
            properties: withAccount(["pad": mcpStringSchema("The pad's slug or id.")]),
            required: ["pad"],
        ),
        mcpToolDescriptor(
            "get_pad_code",
            "Return just the code in a pad: each file with its filename, language, and contents (handles "
                + "both legacy single-file pads and multi-file environments). Use this to read a candidate's "
                + "code without the whole pad object.",
            properties: withAccount([
                "pad": mcpStringSchema("The pad's slug or id."),
                "max_file_chars": mcpIntSchema(
                    "Optional. Truncate each file to this many UTF-8 bytes (default \(defaultMaxFileChars) "
                        + "when omitted). The truncation marker counts toward the budget.",
                    minimum: 1,
                ),
            ]),
            required: ["pad"],
        ),
        mcpToolDescriptor(
            "count_pads",
            "Count pads, optionally filtered, WITHOUT returning the records — one cheap call instead of "
                + "paging every verbose record through the model.",
            properties: withAccount(padFilterProperties),
        ),
        mcpToolDescriptor(
            "aggregate_pads",
            "Group pads by a field and return only the counts (not the records) — e.g. how many pads each "
                + "owner has, over a large org, without blowing the assistant's context.",
            properties: withAccount(padFilterProperties.merging([
                "group_by": mcpStringSchema("Field to group by: owner, language, state, or month."),
            ]) { _, new in new }),
            required: ["group_by"],
        ),
        mcpToolDescriptor(
            "list_pads_compact",
            "Like list_pads but returns only id, title, owner_email, state, language, and created_at per "
                + "pad, so far more rows fit per response.",
            properties: withAccount(pagingProperties),
        ),
        mcpToolDescriptor(
            "list_questions",
            "List the account's question bank with optional page, question sort, text search, and usage categories.",
            properties: withAccount(questionPagingProperties),
        ),
        mcpToolDescriptor(
            "get_question",
            "Get a single question by its numeric id.",
            properties: withAccount(["question": mcpIntSchema("The question's numeric id.", minimum: 1)]),
            required: ["question"],
        ),
        mcpToolDescriptor(
            "count_questions",
            "Count questions in the bank, optionally filtered, WITHOUT returning the records — one cheap "
                + "call instead of paging every verbose record through the model.",
            properties: withAccount(questionFilterProperties),
        ),
        mcpToolDescriptor(
            "aggregate_questions",
            "Group questions by a field and return only the counts (not the records) — e.g. how many "
                + "questions per language or author, over a large bank, without blowing the assistant's "
                + "context.",
            properties: withAccount(questionFilterProperties.merging([
                "group_by": mcpStringSchema("Field to group by: owner, author, language, type, or month."),
            ]) { _, new in new }),
            required: ["group_by"],
        ),
        mcpToolDescriptor(
            "list_questions_compact",
            "Like list_questions but returns only id, title, owner_email, author_name, language, pad_type, "
                + "is_draft, and created_at per question, so far more rows fit per response.",
            properties: withAccount(questionPagingProperties),
        ),
        mcpToolDescriptor(
            "get_quota",
            "Get the organization's pad usage quota.",
            properties: withAccount(),
        ),
        mcpToolDescriptor(
            "get_organization",
            "Get the organization's teams and members.",
            properties: withAccount(),
        ),
    ] + coderPadVariantReadToolDescriptors

/// CoderPad Screen (assessments) tools, offered only when a Screen key is set.
public nonisolated(unsafe) let coderPadScreenToolDescriptors: [[String: Any]] =
    ReviewOperation.all.filter { $0.name.hasPrefix("screen_") }.map(\.descriptor) +
    [
        mcpToolDescriptor(
            "screen_list_campaigns",
            "List the account's CoderPad Screen assessment campaigns. Screen is the automated-assessment "
                + "product, separate from the interview pads.",
            properties: withAccount(),
        ),
        mcpToolDescriptor(
            "screen_list_tests",
            "List Screen test sessions (candidate assessments), optionally filtered by campaign or "
                + "candidate email. Offset-paginated via start/limit.",
            properties: withAccount([
                "campaignId": mcpIntSchema(
                    "Optional. Only sessions in this campaign.",
                    minimum: 1,
                    maximum: maximumScreenID,
                ),
                "candidateEmail": mcpStringSchema(
                    "Optional. Only sessions for this candidate email.",
                    maxLength: maxScreenCandidateEmailCharacters,
                ),
                "start": mcpIntSchema("Optional. Offset of the first session to return.", minimum: 0),
                "limit": mcpIntSchema(
                    "Optional. Maximum number of sessions to return (up to \(maxPaginationLimit)).",
                    minimum: 1,
                    maximum: maxPaginationLimit,
                ),
            ]),
        ),
        mcpToolDescriptor(
            "screen_get_test",
            "Get JSON Screen test details, including available reports and UUID question results. Candidate media is not downloaded.",
            properties: withAccount([
                "test": mcpIntSchema(
                    "The session's numeric id.",
                    minimum: 1,
                    maximum: maximumScreenID,
                ),
                "withCommunityStats": mcpBoolSchema("Optional. Include community statistics in the JSON detail response."),
            ]),
            required: ["test"],
        ),
    ] + coderPadScreenAIToolDescriptors + screenCampaignWriteDescriptors + screenProjectArchiveDescriptors +
    coderPadScreenQuestionReadDescriptors + screenQuestionWriteDescriptors

/// Write tools (create/edit), advertised only when writes are opted in. There is no
/// delete tool by design (#502): deletion stays a human action in the app.
public nonisolated(unsafe) let coderPadWriteToolDescriptors: [[String: Any]] =
    ReviewOperation.all.filter { $0.writes && !$0.name.hasPrefix("screen_") }.map(\.descriptor) +
    [
        mcpToolDescriptor(
            "create_pad",
            "Create a new pad (optionally seeded from a question or starting code). Returns the new pad, "
                + "including its slug/id and URL.",
            properties: withAccount([
                "title": mcpStringSchema("Optional pad title.", maxLength: maxPadTitleCharacters),
                "language": mcpStringSchema(
                    "Optional language key or project-template slug. Use list_languages and get_language for starter-code context.",
                    allowedValues: creatablePadLanguages,
                ),
                "question_id": mcpIntSchema(
                    "Optional question id to seed the pad from. Mutually exclusive with contents.",
                    minimum: 1,
                ),
                "contents": mcpStringSchema(
                    "Optional starting code. Mutually exclusive with question_id. "
                        + "At most \(maxMCPWriteFieldBytes) UTF-8 bytes.",
                ),
                "owner_email": mcpStringSchema(
                    "Optional owner email; defaults to the account's user. Mapped to the API's user_email.",
                    maxLength: maxOwnerEmailBytes,
                ),
                "notes": mcpStringSchema(
                    "Optional private interviewer notes. At most \(maxMCPWriteFieldBytes) UTF-8 bytes.",
                ),
                "team_id": mcpStringSchema(
                    "Optional team UUID to link the pad to (org owners only).",
                    minLength: 36,
                    maxLength: 36,
                ),
                "dry_run": mcpBoolSchema("Validate and preview the request without creating anything."),
            ].merging(["file_contents": questionProjectProperties["file_contents"] ?? [:]]) { _, new in new }
                .merging(padCreationControlProperties) { _, new in new }),
            schemaExtras: [
                "additionalProperties": false,
                "not": ["anyOf": [
                    ["required": ["question_id", "contents"]],
                    ["required": ["question_id", "file_contents"]],
                    ["required": ["contents", "file_contents"]],
                ]],
            ],
            annotations: writeAnnotations(title: "Create pad", destructive: false),
        ),
        mcpToolDescriptor(
            "update_pad",
            "Edit a pad or switch everyone to a bank question. A question switch cannot include language.",
            properties: withAccount([
                "pad": mcpStringSchema("The pad's slug or id."),
                "title": mcpStringSchema("New title.", minLength: 1, maxLength: maxPadTitleCharacters),
                "notes": mcpStringSchema(
                    "New private interviewer notes. At most \(maxMCPWriteFieldBytes) UTF-8 bytes.",
                ),
                "owner_email": mcpStringSchema(
                    "New owner email. Mapped to the API's user_email.",
                    maxLength: maxOwnerEmailBytes,
                ),
                "language": mcpStringSchema(
                    "New language or framework from the Interview API language list.",
                    allowedValues: creatablePadLanguages,
                ),
                "question_id": ["type": "integer", "minimum": 1, "description": "Switch everyone to this bank question."],
                "dry_run": mcpBoolSchema("Validate and preview the request without changing the pad."),
            ].merging(padControlProperties) { _, new in new }),
            required: ["pad"],
            schemaExtras: ["additionalProperties": false],
            annotations: writeAnnotations(title: "Update pad", destructive: true),
        ),
        mcpToolDescriptor(
            "create_question",
            "Create a question in the account's question bank. Returns the new question.",
            properties: withAccount([
                "title": mcpStringSchema(
                    "The question title (required).",
                    minLength: 1,
                ),
                "language": mcpStringSchema(
                    "Optional language or framework from the Interview API language list.",
                    allowedValues: creatablePadLanguages,
                ),
                "description": mcpStringSchema(
                    "Optional Markdown prompt shown to the interviewer. "
                        + "At most \(maxMCPWriteFieldBytes) UTF-8 bytes.",
                ),
                "solution": mcpStringSchema(
                    "Optional reference solution. At most \(maxMCPWriteFieldBytes) UTF-8 bytes.",
                ),
                "contents": mcpStringSchema(
                    "Optional starter code inserted into the session. "
                        + "At most \(maxMCPWriteFieldBytes) UTF-8 bytes.",
                ),
                "dry_run": mcpBoolSchema("Validate and preview the request without creating anything."),
            ].merging(questionSettingProperties) { _, new in new }.merging(questionProjectProperties) { _, new in new }),
            required: ["title"],
            schemaExtras: ["additionalProperties": false, "not": ["required": ["contents", "file_contents"]]],
            annotations: writeAnnotations(title: "Create question", destructive: false),
        ),
        mcpToolDescriptor(
            "update_question",
            "Edit an existing question's title, language, description, solution, or starter code. Cannot "
                + "delete the question.",
            properties: withAccount([
                "question": mcpIntSchema("The question's numeric id.", minimum: 1),
                "title": mcpStringSchema("New title.", minLength: 1),
                "language": mcpStringSchema(
                    "New language or framework from the Interview API language list.",
                    allowedValues: creatablePadLanguages,
                ),
                "description": mcpStringSchema(
                    "New Markdown prompt. At most \(maxMCPWriteFieldBytes) UTF-8 bytes.",
                ),
                "solution": mcpStringSchema(
                    "New reference solution. At most \(maxMCPWriteFieldBytes) UTF-8 bytes.",
                ),
                "contents": mcpStringSchema(
                    "New starter code. At most \(maxMCPWriteFieldBytes) UTF-8 bytes.",
                ),
                "dry_run": mcpBoolSchema("Validate and preview the request without changing the question."),
            ].merging(questionSettingProperties) { _, new in new }.merging(questionProjectProperties) { _, new in new }),
            required: ["question"],
            schemaExtras: ["additionalProperties": false, "not": ["required": ["contents", "file_contents"]]],
            annotations: writeAnnotations(title: "Update question", destructive: true),
        ),
    ] + coderPadVariantWriteToolDescriptors

/// The names of the write tools, gated on the writes opt-in. One set so the `tools/list`
/// filter and the call gate can't drift apart.
public let coderPadWriteToolNames: Set<String> = [
    "add_external_question", "screen_set_campaign_automation",
    "create_pad", "update_pad", "create_question", "update_question",
    "create_question_variant", "update_question_variant", "screen_create_campaign",
    "screen_create_question", "screen_update_question", "screen_upload_project", "screen_upload_logo",
]

/// The names of the Screen tools, advertised only when Screen is configured.
public let coderPadScreenToolNames: Set<String> = [
    "screen_campaign_insights", "screen_campaign_automation", "screen_set_campaign_automation", "screen_playback_events",
    "screen_list_campaigns", "screen_list_tests", "screen_get_test", "screen_ai_assist_conversations", "screen_create_campaign",
    "screen_project_archive", "screen_list_questions", "screen_get_question", "screen_question_insights", "screen_create_question",
    "screen_update_question",
    "screen_upload_project", "screen_upload_logo",
]

/// The full catalog to advertise: Screen tools appear only when Screen is configured, and
/// write tools only when writes are opted in — so a client is never offered a tool it
/// can't use. When Screen or writes are available only on a non-default account, those
/// tools require an explicit `account` selector (#198, #199).
public func coderPadToolDescriptors(
    screenEnabled: Bool,
    writesEnabled: Bool,
    requireAccountForScreen: Bool = false,
    requireAccountForWrites: Bool = false,
    screenWritesEnabled: Bool? = nil,
) -> [[String: Any]] {
    var result = coderPadReadToolDescriptors
    if screenEnabled {
        let screen = coderPadScreenToolDescriptors.filter { descriptor in
            let name = descriptor["name"] as? String ?? ""
            return !coderPadWriteToolNames.contains(name) || (writesEnabled && (screenWritesEnabled ?? true))
        }.map { descriptor in
            let name = descriptor["name"] as? String ?? ""
            let required = requireAccountForScreen || (coderPadWriteToolNames.contains(name) && requireAccountForWrites)
            return required ? requiringAccountArgument(descriptor) : descriptor
        }
        result += screen
    }
    if writesEnabled {
        let descriptors = coderPadWriteToolDescriptors
        let writes = requireAccountForWrites
            ? descriptors.map(requiringAccountArgument)
            : descriptors
        result += writes
    }
    return result
}
