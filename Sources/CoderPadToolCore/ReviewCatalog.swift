import Foundation

public struct ReviewOperation: Sendable {
    public let name: String
    public let summary: String
    public let required: [String]
    public let optional: [String]
    public let writes: Bool

    init(_ name: String, _ summary: String, _ required: [String] = [], _ optional: [String] = [], writes: Bool = false) {
        self.name = name
        self.summary = summary
        self.required = required
        self.optional = optional + (writes ? ["dry_run"] : [])
        self.writes = writes
    }

    var descriptor: [String: Any] {
        var fields: [String: [String: Any]] = [:]
        for key in required + optional {
            switch key {
            case "test", "environment", "page", "per_page", "campaign":
                fields[key] = mcpIntSchema(key, minimum: 1)
            case "include_verbose_events", "dry_run":
                fields[key] = mcpBoolSchema(key)
            case "payload":
                fields[key] = ["type": "object", "description": summary]
            default:
                fields[key] = mcpStringSchema(key)
            }
        }
        return mcpToolDescriptor(name, summary, properties: withAccount(fields), required: required,
                                 annotations: writes ? writeAnnotations(title: summary, destructive: true) : [:])
    }

    public static let all: [ReviewOperation] = [
        .init("list_pad_artifacts", "List private pad artifacts. Provide an artifact name to get its signed URL.",
              ["pad"], ["artifact"]),
        .init("get_environment_file", "Read final file text.", ["environment", "file_id"]),
        .init("list_content_items", "Browse org or coderpad catalogue metadata by cursor.", [],
              ["library", "updated_since", "cursor", "per_page"]),
        .init("get_content_vocabulary", "Get catalogue tags, environments and difficulties."),
        .init("list_organization_pads", "List organization pads.", [], ["page", "sort"]),
        .init("list_organization_questions", "List visible organization questions.", [], ["page", "sort", "language", "pad_type"]),
        .init("list_organization_users", "Find organization users by optional email.", [], ["email"]),
        .init("list_pad_feedback", "List organization support reports.", [], ["page", "sort"]),
        .init("add_external_question", "Activate a new environment. Include question_id, language and contents or file_contents in payload.",
              ["pad", "payload"], writes: true),
        .init("screen_campaign_insights", "Read campaign statistics.", ["campaign"]),
        .init("screen_campaign_automation", "Read campaign rules.", ["campaign"]),
        .init("screen_set_campaign_automation", "Replace all rules with payload containing enabled and rules. Disabling removes automation.",
              ["campaign", "payload"], writes: true),
        .init("screen_playback_events", "Read playback events for a test and question UUID.",
              ["test", "question"], ["include_verbose_events"]),
    ]
}
