import Foundation
import PromptBoardKit

enum RunToolbox {
    static var toolDefinitions: [[String: Any]] { [
        PromptToolbox.makeTool(
            name: "start_run",
            description: "Start a live run of a saved chain in a project folder. The chain is matched by title (exact, else substring). An ambiguous name returns candidates: ask the user which one, do not guess.",
            properties: [
                "chain": ["type": "string", "description": "Chain name"],
                "folder": ["type": "string", "description": "Absolute path of the project folder"],
            ],
            required: ["chain", "folder"]
        ),
        PromptToolbox.makeTool(
            name: "next_step",
            description: "Get the current step of a run. Returns {reread: true} once if the step changed since you last read it, and {status: \"waiting\"} while the run waits for the user.",
            properties: ["run_id": runIDSchema],
            required: ["run_id"]
        ),
        PromptToolbox.makeTool(
            name: "mark_step",
            description: "Report the outcome of the current step and get the next one, or {finished: true}. Use again to repeat a step that has a repeat_max.",
            properties: [
                "run_id": runIDSchema,
                "step": ["type": "integer", "description": "Index of the current step"],
                "status": ["type": "string", "enum": ["done", "again", "failed", "needs_you"]],
                "note": ["type": "string", "description": "What happened, at most 140 characters"],
                "output": ["type": "string", "description": "Optional output; the last 4 KB is kept"],
                "links": ["type": "array", "items": ["type": "string"], "description": "Optional URLs or absolute paths"],
            ],
            required: ["run_id", "step", "status", "note"]
        ),
        PromptToolbox.makeTool(
            name: "edit_steps",
            description: "Add, update or remove steps of a run. update and remove need the step's id and current version. step is the insert position for add. Steps can only be added after the current step.",
            properties: [
                "run_id": runIDSchema,
                "ops": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "properties": [
                            "op": ["type": "string", "enum": ["add", "update", "remove"]],
                            "step": ["type": "integer", "description": "Insert position for add"],
                            "id": ["type": "string", "description": "Step id, for update and remove"],
                            "text": ["type": "string"],
                            "repeat_max": ["type": "integer"],
                            "version": ["type": "integer"],
                        ] as [String: Any],
                        "required": ["op"],
                    ] as [String: Any],
                ] as [String: Any],
            ],
            required: ["run_id", "ops"]
        ),
        PromptToolbox.makeTool(
            name: "end_run",
            description: "End a run. aborted requires a note.",
            properties: [
                "run_id": runIDSchema,
                "outcome": ["type": "string", "enum": ["complete", "aborted"]],
                "note": ["type": "string"],
            ],
            required: ["run_id", "outcome"]
        ),
    ] }

    static func call(name: String, arguments: [String: Any], service: RunService) -> PromptToolbox.CallOutcome? {
        do {
            switch name {
            case "start_run":
                guard let chain = arguments["chain"] as? String, let folder = arguments["folder"] as? String else {
                    throw RunError.invalidParams("start_run requires chain and folder")
                }
                let started = try service.startRun(chain: chain, folder: folder)
                return .success(payload: [
                    "run_id": started.runID.uuidString, "steps": started.steps,
                    "seat": started.seat.rawValue, "register": started.register.rawValue,
                ])
            case "next_step":
                return .success(payload: payload(for: try service.nextStep(runID: try runID(from: arguments))))
            case "mark_step":
                let id = try runID(from: arguments)
                guard let step = arguments["step"] as? Int else { throw RunError.invalidParams("step must be an integer") }
                guard let rawStatus = arguments["status"] as? String, let status = MarkStatus(rawValue: rawStatus) else {
                    throw RunError.invalidParams("status must be done, again, failed or needs_you")
                }
                let reply = try service.markStep(
                    runID: id, step: step, status: status,
                    note: try RunReport.optionalArgument("note", in: arguments, as: String.self, expected: "a string"),
                    output: try RunReport.optionalArgument("output", in: arguments, as: String.self, expected: "a string"),
                    links: try RunReport.optionalArgument("links", in: arguments, as: [String].self, expected: "a list of strings") ?? []
                )
                return .success(payload: payload(for: reply))
            case "edit_steps":
                let id = try runID(from: arguments)
                let steps = try service.editSteps(runID: id, edits: try edits(from: arguments), origin: .agent)
                return .success(payload: ["steps": steps.map(stepPayload)])
            case "end_run":
                let id = try runID(from: arguments)
                guard let rawOutcome = arguments["outcome"] as? String, let outcome = Run.Outcome(rawValue: rawOutcome) else {
                    throw RunError.invalidParams("outcome must be complete or aborted")
                }
                let note = try RunReport.optionalArgument("note", in: arguments, as: String.self, expected: "a string")
                try service.endRun(runID: id, outcome: outcome, note: note)
                return .success(payload: ["ended": true])
            default:
                return nil
            }
        } catch let error as RunError {
            return error.isInvalidParams ? .invalidParams(message: error.message) : .domainError(message: error.message)
        } catch {
            return .domainError(message: error.localizedDescription)
        }
    }

    private static var runIDSchema: [String: Any] {
        ["type": "string", "description": "Run UUID from start_run"]
    }

    private static func runID(from arguments: [String: Any]) throws -> UUID {
        guard let id = (arguments["run_id"] as? String).flatMap(UUID.init(uuidString:)) else {
            throw RunError.invalidParams("run_id must be a UUID")
        }
        return id
    }

    private static func edits(from arguments: [String: Any]) throws -> [StepEdit] {
        guard let ops = arguments["ops"] as? [[String: Any]] else { throw RunError.invalidParams("ops must be a list") }
        return try ops.map { op in
            let step = op["step"] as? Int
            let stepID = (op["id"] as? String).flatMap(UUID.init(uuidString:))
            let version = op["version"] as? Int
            let text = op["text"] as? String
            let repeatMax = op["repeat_max"] as? Int
            switch op["op"] as? String {
            case "add":
                guard let text else { throw RunError.invalidParams("add requires text") }
                return .add(at: step, text: text, repeatMax: repeatMax)
            case "update":
                guard let stepID, let version else { throw RunError.invalidParams("update requires id and version") }
                return .update(step: stepID, version: version, text: text, repeatMax: repeatMax)
            case "remove":
                guard let stepID, let version else { throw RunError.invalidParams("remove requires id and version") }
                return .remove(step: stepID, version: version)
            default:
                throw RunError.invalidParams("op must be add, update or remove")
            }
        }
    }

    private static func payload(for reply: StepReply) -> [String: Any] {
        switch reply {
        case .step(let id, let index, let text, let version, let repeatMax, let userNote):
            var payload: [String: Any] = ["id": id.uuidString, "index": index, "text": text, "version": version]
            payload["repeat_max"] = repeatMax
            payload["user_note"] = userNote
            return payload
        case .reread: return ["reread": true]
        case .waiting(let reason):
            var payload: [String: Any] = ["status": "waiting"]
            payload["reason"] = reason
            return payload
        case .finished: return ["finished": true]
        }
    }

    private static func stepPayload(_ step: Run.Step) -> [String: Any] {
        var payload: [String: Any] = [
            "id": step.id.uuidString, "index": step.index, "text": step.text, "version": step.version, "status": step.status.rawValue,
        ]
        payload["repeat_max"] = step.repeatMax
        return payload
    }
}
