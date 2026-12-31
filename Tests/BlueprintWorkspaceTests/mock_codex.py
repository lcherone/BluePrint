#!/usr/bin/env python3
"""Disposable Codex App Server fixture. No inference, native commands or external writes."""
import base64
import json
import re
import struct
import zlib
from pathlib import Path
import sys
import threading
import time
import uuid

folder = Path(__file__).resolve().parent
send_lock = threading.Lock()
state_lock = threading.RLock()
threads = {}
turns = {}
pending = {}
thread_count = 0
turn_count = 0
allowance_count = 0
# A new peer must never attribute a new turn to a previous process’s saved report.
peer_id = uuid.uuid4().hex

def stored_turn(thread):
    """Expose a separately persisted read-only history fixture when configured."""
    found = turns.get(thread)
    if found is not None:
        return found
    marker = folder / "stored-turn-state.json"
    if marker.exists():
        record = json.loads(marker.read_text())
        if record.get("threadId") == thread:
            return {"id": record["turnId"], "status": record["status"], "items": record.get("items", [])}
    return None

def fixture_png(private_marker=False):
    """Return a valid tiny synthetic PNG, with no external image generation."""
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    header = struct.pack(">IIBBBBB", 8, 8, 8, 2, 0, 0, 0)
    # The magenta square stands in for sensitive pixels without using real data.
    pixels = b"".join(b"\0" + b"".join(
        bytes([240, 0, 150] if private_marker and 2 <= x < 6 and 2 <= y < 6 else [36, 84, 214])
        for x in range(8)) for y in range(8))
    return base64.b64encode(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
        + chunk(b"IDAT", zlib.compress(pixels)) + chunk(b"IEND", b"")).decode()

def send(message):
    with send_lock:
        print(json.dumps(message), flush=True)

def workbook_review_calls(thread, turn):
    """Exercise the isolated review boundary, exact page coverage and staged changes."""
    calls = [
        ("workbook-forbidden-save", "save_artifact", {"path": ".blueprint/forbidden.md", "text": "Forbidden"}),
        ("workbook-forbidden-task", "prepare_development_task", {"brief": "Forbidden"}),
        ("workbook-inventory", "discover_workbook_files", {"offset": 0, "limit": 50}),
        ("workbook-premature-submit", "submit_workbook_review", {"summary": "Unread workbook", "issues": []}),
        ("workbook-read-product", "read_workbook_file", {"path": ".blueprint/product.md", "offset": 0, "limit": 50000}),
        ("workbook-read-audit-first", "read_workbook_file", {"path": ".blueprint/audits/external.md", "offset": 0, "limit": 50000}),
        ("workbook-unread-stage", "stage_workbook_edit", {"path": ".blueprint/audits/external.md", "action": "remove", "reason": "Unread plan"}),
        ("workbook-read-audit-tail", "read_workbook_file", {"path": ".blueprint/audits/external.md", "offset": 50000, "limit": 50000}),
        ("workbook-read-retired", "read_workbook_file", {"path": ".blueprint/retired.md", "offset": 0, "limit": 50000}),
        ("workbook-traversal", "stage_workbook_edit", {"path": ".blueprint/../forbidden.md", "action": "write", "text": "Forbidden", "reason": "Bad path"}),
        ("workbook-core-remove", "stage_workbook_edit", {"path": ".blueprint/product.md", "action": "remove", "reason": "Core document"}),
        ("workbook-stage-product", "stage_workbook_edit", {"path": ".blueprint/product.md", "action": "write", "text": "# Product\nPreserved requirement.\nPreviously verified plan: fixture check passed.\n", "reason": "Preserve completed plan evidence."}),
        ("workbook-stage-index", "stage_workbook_edit", {"path": ".blueprint/index.md", "action": "write", "text": "# Workbook\n[Product](product.md)\n[Outstanding audit](audits/external.md)\n", "reason": "Index the external plan."}),
        ("workbook-stage-remove", "stage_workbook_edit", {"path": ".blueprint/retired.md", "action": "remove", "reason": "Verified result consolidated into product.md."}),
        ("workbook-submit", "submit_workbook_review", {"summary": "Consolidate the verified plan; keep the external audit outstanding.", "issues": ["The external audit still needs implementation."]}),
    ]
    if (folder / "Project" / ".blueprint" / "workbook-status.md").exists():
        calls.insert(-1, ("workbook-read-coverage", "read_workbook_file", {"path": ".blueprint/workbook-status.md", "offset": 0, "limit": 50000}))
    turn["workbookCalls"] = calls
    send_workbook_call(thread, turn)

def send_workbook_call(thread, turn):
    """Send the next callback only after the preceding response was observed."""
    calls = turn["workbookCalls"]
    if not calls:
        plan_summary(thread, turn, "Mock workbook review completed.")
        return
    kind, tool, arguments = calls.pop(0)
    request = f"fixture-{kind}-{turn['id']}"
    pending[request] = (thread, turn, kind)
    send({"id": request, "method": "item/tool/call", "params": {"threadId": thread, "turnId": turn["id"], "tool": tool, "arguments": arguments}})

def reply(identifier, result):
    send({"id": identifier, "result": result})

def delayed_session_listing(identifier, result):
    """Release an older captured listing after a newer request has completed."""
    release = folder / "release-session-list"
    (folder / "captured-session-list").touch()
    while not release.exists():
        time.sleep(.02)
    release.unlink()
    reply(identifier, result)

def held_allowance(identifier, result):
    """Hold a managed allowance reply without blocking concurrent server notifications."""
    release = folder / "release-allowance"
    (folder / "captured-allowance").touch()
    while not release.exists():
        time.sleep(.02)
    release.unlink()
    reply(identifier, result)

def held_recommendation_plan(thread, turn):
    """Hold terminal notification after the plan callback has been accepted."""
    release = folder / "release-recommendation-plan"
    (folder / "accepted-recommendation-plan").touch()
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline and not release.exists():
        time.sleep(.02)
    if turn["status"] == "inProgress":
        plan_summary(thread, turn, "Mock held recommendation plan completed.")

def held_development_thread(identifier, result):
    """Allow the fixture to edit the workbook while the writer starts."""
    release = folder / "release-development-thread"
    (folder / "captured-development-thread").touch()
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline and not release.exists():
        time.sleep(.02)
    reply(identifier, result)

def event(method, params):
    send({"method": method, "params": params})

def event_item(thread, turn, item):
    text = item.get("text", "")
    if item.get("type") == "agentMessage" and turn.get("workbookPaths") and "Blueprint workbook: " not in text:
        lines = text.splitlines()
        marker = next((line for line in reversed(lines) if line.startswith(("Blueprint task result: ", "Blueprint routine result: "))), None)
        if marker and marker == lines[-1]:
            status = "remaining" if marker.endswith("incomplete") else "verified" if marker.endswith("complete") else "reference"
            records = ["Blueprint workbook: " + json.dumps({"path": path, "status": status,
                       "detail": "Synthetic fixture coverage for the submitted document."}) for path in turn["workbookPaths"]]
            item = {**item, "text": "\n".join(lines[:-1] + records + [marker])}
    turn["items"].append(item)
    event("item/completed", {"threadId": thread, "turnId": turn["id"], "item": item})

def complete(thread, turn, status):
    turn["status"] = status
    usage = {"inputTokens": 12000, "cachedInputTokens": 10000, "outputTokens": 300,
             "reasoningOutputTokens": 100, "totalTokens": 12300}
    event("thread/tokenUsage/updated", {"threadId": thread, "turnId": turn["id"],
          "tokenUsage": {"total": usage, "last": usage, "modelContextWindow": 256000}})
    event("turn/completed", {"threadId": thread, "turn": {"id": turn["id"], "status": status}})

def navigable_product_test(thread, turn):
    """Deliver progress and completion only after the fixture switches projects."""
    def wait_for(name):
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline and turn["status"] == "inProgress":
            if (folder / name).exists():
                return True
            time.sleep(0.02)
        return False

    if not wait_for("test-navigation-progress"):
        return
    with state_lock:
        event_item(thread, turn, {"type": "subAgentActivity", "id": "navigation-specialist", "agentThreadId": "navigation-visual",
                                 "agentPath": "Navigation specialist", "kind": "started"})
        check = {"id": "navigation", "title": "Project navigation", "status": "issue", "method": "automated",
                 "evidence": "Progress delivered while visiting the other project"}
        finding = {"key": "navigation-fixture", "title": "Project navigation fixture", "discipline": "Functionality",
                   "area": "Project navigation", "category": "improvement", "priority": "normal", "method": "automated",
                   "observed": "Synthetic progress", "expected": "Restore the originating review", "evidence": check["evidence"],
                   "action": "Verify the review", "acceptance": "Return to its project"}
        item = {"type": "agentMessage", "id": "navigation-report",
                "text": "Blueprint test check: " + json.dumps(check) + "\nBlueprint test finding: " + json.dumps(finding)}
        event_item(thread, turn, item)
        request = "navigation-question"
        pending[request] = (thread, turn, "test-navigation")
        question = {"id": "continue", "header": "Continue", "question": "Continue the fixture?", "options": []}
        send({"id": request, "method": "item/tool/requestUserInput",
              "params": {"threadId": thread, "turnId": turn["id"], "questions": [question]}})
    if not wait_for("test-navigation-complete"):
        return
    with state_lock:
        event_item(thread, turn, item)
        complete(thread, turn, "completed")
        event("turn/completed", {"threadId": thread, "turn": {"id": turn["id"], "status": "completed"}})

def plan_summary(thread, turn, message):
    event("item/agentMessage/delta", {"threadId": thread, "turnId": turn["id"], "delta": message})
    event_item(thread, turn, {"type": "agentMessage", "id": "fixture-plan-" + turn["id"], "text": message})
    complete(thread, turn, "completed")

def request_tool(thread, turn, target=None, stale=False):
    identifier = f"fixture-{'stale-' if stale else ''}tool-{turn['id']}"
    pending[identifier] = (thread, turn, "stale-tool" if stale else "tool")
    send({"id": identifier, "method": "item/tool/call", "params": {
        "threadId": thread, "turnId": target or turn["id"], "tool": "save_artifact",
        "arguments": {"path": ".blueprint/stale-fixture.md" if stale else ".blueprint/mock-plan.md",
                      "text": "# Disposable planning fixture\nVerified tool callback.\n"}}})

def conflict_tool(thread, turn, kind, text=None, **page):
    """Exercise a paged read and compare-before-write around an external edit."""
    identifier = f"fixture-{kind}-{turn['id']}"
    pending[identifier] = (thread, turn, kind)
    arguments = {"path": ".blueprint/mock-plan.md"}
    reading = kind in ("conflict-first-page", "conflict-stable-page", "conflict-next-page", "conflict-read")
    if reading:
        arguments.update(page)
    else:
        arguments["text"] = text or "# Conflicting fixture write\n"
    send({"id": identifier, "method": "item/tool/call", "params": {
        "threadId": thread, "turnId": turn["id"],
        "tool": "read_artifact" if reading else "save_artifact",
        "arguments": arguments}})

def wait_for_conflict(thread, turn):
    marker = folder / "emit-tool"
    while not marker.exists():
        if turn["status"] != "inProgress":
            return
        time.sleep(.02)
    with state_lock:
        if turn["status"] != "inProgress":
            return
        marker.unlink()
        conflict_tool(thread, turn, "conflict-next-page", offset=4)

def burst_activity(thread, turn, count=300, pace=0):
    """Simulate a large, fast command feed without executing anything."""
    for index in range(count):
        with state_lock:
            if turn["status"] != "inProgress":
                return
            item = {"type": "commandExecution", "id": f"burst-{index}",
                    "status": "completed", "command": f"fixture diagnostic {index}",
                    "aggregatedOutput": ("UNICODE_HEAD " + "🚀" * 8_000 + " UNICODE_TAIL"
                                         if index == count - 1 else "Synthetic output line " * 400)}
            event_item(thread, turn, item)
        if pace:
            time.sleep(pace)
    with state_lock:
        event_item(thread, turn, {"type": "agentMessage", "id": f"fixture-burst-{turn['id']}",
            "text": "Synthetic command burst completed."})
        complete(thread, turn, "completed")

def finish_timed_routine_turn(thread, turn, marker, report):
    """Send the normal terminal report once the fixture releases this turn."""
    deadline = time.monotonic() + 8
    while not (folder / marker).exists() and time.monotonic() < deadline and turn["status"] == "inProgress":
        time.sleep(0.02)
    with state_lock:
        if turn["status"] != "inProgress":
            return
        if not (folder / marker).exists():
            complete(thread, turn, "failed")
            return
        event_item(thread, turn, {"type": "commandExecution", "id": "timed-check-" + turn["id"],
            "status": "completed", "command": "swift test", "exitCode": 0})
        event_item(thread, turn, {"type": "agentMessage", "id": "timed-report-" + turn["id"],
            "text": report + "\nBlueprint routine result: progress"})
        complete(thread, turn, "completed")

def timed_routine_continuation(thread, turn):
    """Hold the continuation open until the Workspace observes its target."""
    with state_lock:
        active_request = request_approval(thread, turn, "command")
        request_approval(thread, turn, "command")
        queued_request = request_approval(thread, turn, "question")
    for request in [queued_request, active_request]:
        marker = folder / f"resolve-{request}"
        while not marker.exists() and turn["status"] == "inProgress":
            time.sleep(0.05)
        with state_lock:
            if turn["status"] != "inProgress":
                return
            pending.pop(request, None)
            event("serverRequest/resolved", {"threadId": thread, "requestId": request})
    finish_timed_routine_turn(thread, turn, "finish-timed-continuation", "Final timed continuation report.")

def request_approval(thread, turn, kind):
    identifier = f"fixture-{kind}-{turn['id']}"
    params = {"threadId": thread, "turnId": turn["id"], "itemId": f"fixture-{kind}"}
    if kind == "question":
        method = "item/tool/requestUserInput"
        params["questions"] = [{"id": "fixture-choice", "header": "Fixture choice",
            "question": "Choose an option for this disposable test.", "isOther": True,
            "options": [{"label": "Option A", "description": "Synthetic answer A"},
                        {"label": "Option B", "description": "Synthetic answer B"}]},
            {"id": "fixture-fixed", "question": "Choose the fixed option.", "options": [{"label": "Fixed"}]},
            {"id": "fixture-secret", "question": "Enter a disposable secret value.", "isSecret": True, "options": []}]
    elif kind == "permissions":
        method = "item/permissions/requestApproval"
        params["reason"] = "Synthetic permission request. Nothing will execute."
        params["permissions"] = {"network": {"enabled": True}}
    elif kind in ("computer", "computer-other", "computer-stale", "computer-invalid"):
        method = "mcpServer/elicitation/request"
        app = "Fixture Calculator" if kind != "computer-other" else "Fixture Editor"
        params.update({"serverName": "cua_repl", "environmentId": "local", "mode": "form",
                       "message": f'Allow Computer Use to use "{app}"?',
                       "requestedSchema": {"type": "object", "properties": {}}})
        if kind == "computer-stale":
            params["turnId"] = "stale-turn"
        if kind == "computer-invalid":
            params["requestedSchema"]["properties"] = {"unexpected": {"type": "string"}}
    elif kind == "unsupported":
        method = "item/fileChange/requestApproval"
        params.update({"reason": "Synthetic unsupported decision list", "availableDecisions": ["acceptForSession"],
                       "grantRoot": str(folder / "synthetic-session-root")})
    else:
        method = "item/commandExecution/requestApproval"
        params.update({"command": "printf 'disposable approval fixture'",
            "availableDecisions": ["accept", "decline", "cancel"]})
    pending[identifier] = (thread, turn, kind)
    send({"id": identifier, "method": method, "params": params})
    return identifier

def approval_wait(thread, turn):
    marker = folder / "emit-approval"
    while not marker.exists():
        if turn["status"] != "inProgress":
            return
        time.sleep(.05)
    with state_lock:
        if turn["status"] != "inProgress" or not marker.exists():
            return
        choice = marker.read_text().strip()
        marker.unlink()
        if choice == "update-progress":
            event("turn/plan/updated", {"threadId": thread, "turnId": turn["id"],
                "plan": [{"step": "Check progress observation", "status": "inProgress"}]})
            threading.Thread(target=approval_wait, args=(thread, turn), daemon=True).start()
            return
        if choice == "progress-change":
            event_item(thread, turn, {"type": "fileChange", "id": choice, "status": "completed",
                "changes": [{"path": ".blueprint/index.md", "kind": {"type": "update"}, "diff": "Synthetic progress change"}]})
            threading.Thread(target=approval_wait, args=(thread, turn), daemon=True).start()
            return
        if choice in ("checkpoint-first", "checkpoint-second"):
            event_item(thread, turn, {"type": "commandExecution", "id": choice,
                "status": "completed", "command": f"verify fixture {choice}", "exitCode": 0})
            threading.Thread(target=approval_wait, args=(thread, turn), daemon=True).start()
            return
        wrapper = './scripts/test.sh inspector; result=$?; exit "$result"'
        if choice == "status-long-complete":
            event_item(thread, turn, {"type": "commandExecution", "id": "status-long", "status": "completed",
                "command": wrapper, "exitCode": 0, "aggregatedOutput": "Final fixture command output."})
            for identifier, exit_fields in (("status-nonzero", {"exitCode": 1}), ("status-missing", {})):
                event_item(thread, turn, {"type": "commandExecution", "id": identifier, "status": "completed",
                    "command": wrapper, **exit_fields})
            threading.Thread(target=approval_wait, args=(thread, turn), daemon=True).start()
            return
        if choice in ("status-burst", "status-long", "status-approval"):
            command = "git status" if choice == "status-approval" else "swift test"
            if choice == "status-long":
                command = wrapper
            item = {"type": "commandExecution", "id": choice, "status": "inProgress", "command": command}
            event("item/started", {"threadId": thread, "turnId": turn["id"], "item": item})
            if choice != "status-approval":
                event("item/commandExecution/outputDelta", {"threadId": thread, "turnId": turn["id"],
                    "itemId": choice, "delta": "Fixture command output."})
            if choice == "status-burst":
                for delta in ("\nAPI_", "KEY=synthetic-disposable-output"):
                    event("item/commandExecution/outputDelta", {"threadId": thread, "turnId": turn["id"],
                        "itemId": choice, "delta": delta})
                event_item(thread, turn, {**item, "status": "completed", "exitCode": 0})
            if choice == "status-approval":
                request_approval(thread, turn, "approval")
            else:
                threading.Thread(target=approval_wait, args=(thread, turn), daemon=True).start()
            return
        if choice in ("milestone-first", "milestone-repeat"):
            event_item(thread, turn, {"type": "agentMessage", "id": choice,
                "text": "Fixture milestone\nAPI_KEY=synthetic-disposable-value"})
            threading.Thread(target=approval_wait, args=(thread, turn), daemon=True).start()
            return
        if choice in ("complete", "fail"):
            if choice == "complete":
                event_item(thread, turn, {"type": "commandExecution", "id": "fixture-inspect-" + turn["id"],
                    "status": "completed", "command": "read fixture context", "exitCode": 0})
            event_item(thread, turn, {"type": "agentMessage", "id": "fixture-result-" + turn["id"],
                "text": "Mock development completed.\nBlueprint task result: complete"})
            complete(thread, turn, "completed" if choice == "complete" else "failed")
            return
        if choice == "computer-pair":
            kinds = ["computer-stale", "computer-invalid", "computer", "computer-other"]
        elif choice == "all":
            kinds = ["approval", "question", "permissions"]
        else:
            kinds = [choice if choice in ("question", "permissions", "unsupported", "computer") else "approval"]
        for kind in kinds:
            request_approval(thread, turn, kind)

for line in sys.stdin:
    incoming = json.loads(line)
    method = incoming.get("method")
    identifier = incoming.get("id")
    params = incoming.get("params", {})
    with state_lock:
        if method is None and identifier in pending:
            thread, turn, kind = pending.pop(identifier)
            result = incoming.get("result", {})
            (folder / f"decision-{kind}.json").write_text(json.dumps(result))
            if kind == "approval":
                (folder / "decision.json").write_text(json.dumps(result))
            if kind == "question":
                secret_answers = result.get("answers", {}).get("fixture-secret", {}).get("answers", [])
                if secret_answers:
                    # Exercise the client's active-session redaction without any real credentials.
                    event_item(thread, turn, {"type": "commandExecution", "id": "fixture-secret-output-" + turn["id"],
                        "status": "completed", "command": "Synthetic private-value test",
                        "aggregatedOutput": "Fixture echoed " + secret_answers[0]})
                    # A complete secret crosses an ordinary retained-head boundary in the raw diagnostic.
                    bounded_echo = "a" * 2640 + secret_answers[0] + "b" * 24000 + "\nFinal bounded diagnostic"
                    event_item(thread, turn, {"type": "commandExecution", "id": "fixture-bounded-secret-" + turn["id"],
                        "status": "completed", "command": "Synthetic bounded private-value test", "aggregatedOutput": bounded_echo})
            if kind in ("stale-tool", "stale-queue", "test-navigation"):
                continue
            if kind.startswith("workbook-"):
                if turn["status"] == "inProgress":
                    send_workbook_call(thread, turn)
                continue
            if kind.startswith("computer-loop-"):
                continue
            if kind == "conflict-first-page":
                conflict_tool(thread, turn, "conflict-stable-page", offset=4, limit=4)
                continue
            if kind == "conflict-stable-page":
                threading.Thread(target=wait_for_conflict, args=(thread, turn), daemon=True).start()
                continue
            if kind == "conflict-next-page":
                conflict_tool(thread, turn, "conflict-write")
                continue
            if kind == "conflict-write":
                conflict_tool(thread, turn, "conflict-read")
                continue
            if kind == "conflict-read":
                items = result.get("contentItems", [])
                latest = items[0].get("text", "") if items else ""
                conflict_tool(thread, turn, "conflict-retry", latest + "\nMerged by fixture.\n")
                continue
            if kind == "conflict-retry":
                plan_summary(thread, turn, "Mock conflict reread completed.")
                continue
            if turn["status"] != "inProgress":
                continue
            if any(value[1] is turn and value[2] not in ("stale-tool", "stale-queue") for value in pending.values()):
                continue
            if kind == "prepare-task" and result.get("success") and (folder / "hold-recommendation-plan").exists():
                threading.Thread(target=held_recommendation_plan, args=(thread, turn), daemon=True).start()
            elif kind in ("tool", "queue", "development-history", "task-queue", "prepare-task", "discovery") or kind.startswith("idea-"):
                plan_summary(thread, turn, "Mock planning tool response observed.")
            else:
                event_item(thread, turn, {"type": "agentMessage", "id": "fixture-result-" + turn["id"],
                    "text": "Mock user response observed. No command executed."})
                complete(thread, turn, "interrupted" if result.get("decision") == "cancel" else "completed")
        elif method == "initialize":
            reply(identifier, {"userAgent": "blueprint-disposable-approval-fixture"})
        elif method == "initialized":
            pass
        elif method == "account/read":
            reply(identifier, {"account": {"type": "chatgpt", "planType": "fixture"}})
        elif method == "account/login/start":
            host = "evilopenai.com" if (folder / "bad-login").exists() else "auth.openai.com"
            reply(identifier, {"type": "chatgpt", "loginId": "fixture-login", "authUrl": f"https://{host}/fixture"})
        elif method == "account/login/cancel":
            reply(identifier, {"status": "canceled"})
            event("account/login/completed", {"loginId": params.get("loginId"), "success": False, "error": "Fixture canceled"})
        elif method == "model/list":
            model = {"id": "fixture-model", "displayName": "Fixture Model", "isDefault": True,
                "supportedReasoningEfforts": [{"reasoningEffort": "low"}, {"reasoningEffort": "medium"}], "defaultReasoningEffort": "low"}
            extra = {"id": "fixture-extra", "displayName": "Fixture Extra",
                "supportedReasoningEfforts": [{"reasoningEffort": "medium"}], "defaultReasoningEffort": "medium"}
            account_change = folder / "model-page-account-update"
            if params.get("cursor") == "fixture-stale-model-page":
                (folder / "stale-model-page-requested").touch()
                reply(identifier, {"data": [], "nextCursor": None})
            elif account_change.exists():
                account_change.unlink()
                event("account/updated", {})
                reply(identifier, {"data": [extra], "nextCursor": "fixture-stale-model-page"})
            elif (folder / "fail-model-list").exists():
                send({"id": identifier, "error": {"code": -32000, "message": "Fixture model discovery failed"}})
            elif (folder / "paginate-model-list").exists():
                if params.get("cursor") == "fixture-next-model-page":
                    reply(identifier, {"data": [extra, model], "nextCursor": None})
                else:
                    reply(identifier, {"data": [extra], "nextCursor": "fixture-next-model-page"})
            else:
                reply(identifier, {"data": [model]})
        elif method == "account/rateLimits/read":
            allowance_count += 1
            (folder / "allowance-request-count").write_text(str(allowance_count))
            delay = folder / "delay-allowance"
            if delay.exists():
                try:
                    time.sleep(min(2.0, max(0.0, float(delay.read_text().strip()))))
                except ValueError:
                    pass
            allowed = not (folder / "deny-allowance").exists()
            if (folder / "account-change-during-allowance").exists():
                (folder / "account-change-during-allowance").unlink()
                event("account/updated", {})
            result = {"ordinaryUsageAllowed": allowed, "rateLimits": {"primary": {"usedPercent": 0 if allowed else 100}}}
            if (folder / "hold-allowance").exists():
                (folder / "hold-allowance").unlink()
                threading.Thread(target=held_allowance, args=(identifier, result), daemon=True).start()
            else:
                reply(identifier, result)
        elif method in ("thread/start", "thread/resume"):
            thread_count += 1
            thread = params.get("threadId", f"mock-thread-{peer_id}-{thread_count}")
            read_only = params.get("sandbox") == "read-only"
            threads[thread] = "image" if read_only and params.get("config", {}).get("features.image_generation") else "readOnly" if read_only else "workspaceWrite"
            cwd = str(Path(params.get("cwd", ".")).resolve())
            delay = folder / "delay-thread-start"
            if delay.exists():
                (folder / "captured-thread-start").touch()
                time.sleep(min(2, max(0, float(delay.read_text()))))
            if (folder / "account-change-during-thread").exists():
                (folder / "account-change-during-thread").unlink()
                event("account/updated", {})
            if read_only and not params.get("config", {}).get("features.image_generation"):
                (folder / "planning-thread-params.json").write_text(json.dumps(params))
            if not read_only:
                (folder / "development-thread-params.json").write_text(json.dumps(params))
            result = {"model": params.get("model", "fixture-model"), "modelProvider": "openai", "runtimeWorkspaceRoots": params.get("runtimeWorkspaceRoots", []), "sandbox": {"type": "readOnly" if read_only else "workspaceWrite", "networkAccess": False, "writableRoots": []},
                "isolatedDynamicTools": bool(params.get("isolatedDynamicTools")), "approvalPolicy": params.get("approvalPolicy", "never"),
                "approvalsReviewer": params.get("approvalsReviewer", "user"), "cwd": cwd,
                "thread": {"id": thread, "cwd": cwd, "modelProvider": "openai", "environments": [], "ephemeral": bool(params.get("ephemeral"))}}
            if params.get("config", {}).get("sandbox_workspace_write.exclude_tmpdir_env_var"):
                result["sandbox"]["excludeTmpdirEnvVar"] = True
                result["sandbox"]["excludeSlashTmp"] = params["config"].get("sandbox_workspace_write.exclude_slash_tmp") is True
                if (folder / "unsafe-test-sandbox").exists():
                    result["sandbox"]["excludeSlashTmp"] = False
                snapshot = Path(cwd)
                control = snapshot / "fixturep.txt"
                assert (snapshot / "source.txt").read_text().startswith("preserve source")
                assert "Account forms use 16-point insets." in (snapshot / ".blueprint/product.md").read_text()
                for excluded in (".npmrc", ".env.fixture", "private-fixture.txt", ".pem", "settings/local state"):
                    assert not (snapshot / excluded).exists(), excluded
                assert control.read_text() == "safe literal control"
                custom = snapshot / "fixture[private].txt"
                if (snapshot / "default-policy-control.txt").exists():
                    assert custom.read_text() == "safe second-project control"
                else:
                    assert not custom.exists()
                for file in snapshot.rglob("*"):
                    if file.is_file():
                        content = file.read_bytes()
                        assert not any(marker in content for marker in (
                            b"synthetic-credential-7d91", b"synthetic-private-state-a36e", b"synthetic-env-10ff"))
                count_path = folder / "test-thread-count"
                count_path.write_text(str(1 + (int(count_path.read_text()) if count_path.exists() else 0)))
                (folder / "test-thread-params.json").write_text(json.dumps(params))
            hold = folder / "hold-development-thread"
            if not read_only and hold.exists():
                hold.unlink()
                threading.Thread(target=held_development_thread, args=(identifier, result), daemon=True).start()
            else:
                reply(identifier, result)
        elif method == "config/read":
            reply(identifier, {"config": {}})
        elif method == "thread/list":
            listing = folder / "saved-session-list.json"
            result = {"data": json.loads(listing.read_text()) if listing.exists() else [], "nextCursor": None}
            hold = folder / "hold-session-list"
            account_change = folder / "session-list-account-update"
            if account_change.exists():
                account_change.unlink()
                event("account/updated", {})
            if hold.exists():
                hold.unlink()
                threading.Thread(target=delayed_session_listing, args=(identifier, result), daemon=True).start()
            else:
                reply(identifier, result)
        elif method == "thread/compact/start":
            thread = params["threadId"]
            assert turns[thread]["status"] == "completed"
            turn_count += 1
            turn = {"id": f"mock-compact-{peer_id}-{turn_count}", "status": "inProgress", "items": []}
            turns[thread] = turn
            (folder / "routine-compaction-thread").write_text(thread)
            reply(identifier, {})
            event("turn/started", {"threadId": thread, "turn": {"id": turn["id"]}})
            if (folder / "hold-context-refresh").exists():
                (folder / "context-refresh-held").touch()
                continue
            event_item(thread, turn, {"type": "contextCompaction", "id": "mock-context-compaction"})
            complete(thread, turn, "completed")
        elif method == "thread/turns/list":
            turn = stored_turn(params.get("threadId"))
            data = [{k: turn[k] for k in ("id", "status", "error") if k in turn}] if turn else []
            reply(identifier, {"data": data, "nextCursor": None})
        elif method == "thread/items/list":
            turn = stored_turn(params.get("threadId"))
            account_change = folder / "session-history-account-update"
            cursor = None
            if account_change.exists():
                account_change.unlink()
                event("account/updated", {})
                cursor = "fixture-stale-page"
            if params.get("cursor") == "fixture-stale-page":
                (folder / "stale-session-page-requested").touch()
            entries = turn["items"] if turn else []
            if params.get("sortDirection") == "desc":
                entries = list(reversed(entries))
            requested_cursor = str(params.get("cursor") or "0")
            offset = int(requested_cursor) if requested_cursor.isdigit() else 0
            limit = params.get("limit", 50)
            page = entries[offset:offset + limit]
            next_cursor = cursor or (str(offset + limit) if offset + limit < len(entries) else None)
            reply(identifier, {"data": [{"item": item} for item in page], "nextCursor": next_cursor})
        elif method == "thread/images/read":
            turn = stored_turn(params.get("threadId"))
            item = next((item for item in turn["items"] if item["id"] == params.get("itemId")), None) if turn else None
            if turn and turn["id"] == params.get("turnId") and params.get("index") == 0 and item and item.get("fileId") == "fixture-file-reference":
                reads = folder / "image-read-requests.json"
                previous_reads = json.loads(reads.read_text()) if reads.exists() else []
                reads.write_text(json.dumps(previous_reads + [params]))
                reply(identifier, {"result": fixture_png()})
            elif turn and turn["id"] == params.get("turnId") and item and item.get("imageRef") == {
                    "turnId": params.get("turnId"), "itemId": params.get("itemId"), "index": params.get("index"), "sourceKey": params.get("sourceKey")}:
                reads = folder / "image-read-requests.json"
                previous_reads = json.loads(reads.read_text()) if reads.exists() else []
                reads.write_text(json.dumps(previous_reads + [params]))
                reply(identifier, {"result": fixture_png()})
            elif turn and turn["id"] == params.get("turnId") and item and item.get("fileId") == "fixture-unavailable-reference":
                send({"id": identifier, "error": {"code": -32000, "message": "Fixture referenced image unavailable"}})
            else:
                send({"id": identifier, "error": {"code": -32000, "message": "Wrong generated image identity"}})
        elif method == "turn/start":
            turn_count += 1
            (folder / "turn-request-count").write_text(str(turn_count))
            thread = params["threadId"]
            prompt = " ".join(item.get("text", "") for item in params.get("input", []))
            intent_path = folder / "assert-intent-path"
            product_test = prompt.startswith("BLUEPRINT PRODUCT TEST REVIEW")
            if product_test and intent_path.exists():
                records = json.loads(Path(intent_path.read_text()).read_text())
                if not any(record.get("productTestRuns") and record["productTestRuns"][-1].get("threadID") == thread
                           and record["productTestRuns"][-1].get("submissionPending") is True for record in records):
                    send({"id": identifier, "error": {"code": -32000, "message": "Fixture did not observe durable test submission intent"}})
                    continue
            elif threads.get(thread) == "workspaceWrite" and intent_path.exists():
                records = json.loads(Path(intent_path.read_text()).read_text())
                expected_revision = None
                if prompt.startswith(("Work in the selected workspace.", "Implement the current Blueprint specification")):
                    expected_revision = prompt.split("Specification revision: ", 1)[1].split(".", 1)[0]
                if not any(record.get("buildThread") == thread and record.get("buildSubmissionPending") is True
                           and record.get("pendingBuildRevision") == expected_revision for record in records):
                    send({"id": identifier, "error": {"code": -32000, "message": "Fixture did not observe durable submission intent"}})
                    continue
            elif threads.get(thread) in ("readOnly", "image") and intent_path.exists():
                records = json.loads(Path(intent_path.read_text()).read_text())
                if not any(record.get("messages") and record["messages"][-1].get("role") == "user"
                           and record["messages"][-1].get("status") == "pending" for record in records):
                    send({"id": identifier, "error": {"code": -32000, "message": "Fixture did not observe durable planning or image request"}})
                    continue
            previous = turns.get(thread)
            turn = {"id": f"mock-turn-{peer_id}-{turn_count}", "status": "inProgress", "items": []}
            if "Submitted Markdown paths (JSON strings):\n" in prompt:
                inventory = prompt.rsplit("Submitted Markdown paths (JSON strings):\n", 1)[1].split("Supporting reference paths", 1)[0]
                turn["workbookPaths"] = [json.loads(line) for line in inventory.splitlines() if line.startswith('"')]
            if threads.get(thread) == "workspaceWrite" and (folder / "fixture-timed-completion").exists():
                with (folder / "timed-turn-requests").open("a") as requests:
                    requests.write(f"{thread} {turn['id']}\n")
            turns[thread] = turn
            text = prompt.rsplit("\nUser: ", 1)[-1].lower()
            if product_test:
                (folder / "product-test-prompt.txt").write_text(prompt)
                event("turn/started", {"threadId": thread, "turn": {"id": turn["id"]}})
                if "fixture test navigation" in prompt:
                    reply(identifier, {"turn": {"id": turn["id"], "status": "inProgress"}})
                    threading.Thread(target=navigable_product_test, args=(thread, turn), daemon=True).start()
                    continue
                if "fixture recovery citation" in prompt:
                    saved = next(record["productTestRuns"][-1] for record in records
                                 if record.get("productTestRuns") and record["productTestRuns"][-1].get("threadID") == thread)
                    assert saved["requirementEvidence"]["revision"] == saved["revision"]
                    items = []
                    for key, section, quote in [
                        ("recovery-first", "Confirmed requirements", "Use the original width."),
                        ("recovery-second", "Confirmed requirements", "Use the original width."),
                        ("recovery-proposal", "Proposed layout", "Use the proposed width."),
                    ]:
                        report = dict(key=key, title=key, discipline="Visual design", area=key, category="defect",
                                      priority="normal", method="source", observed="Observed", expected="Expected",
                                      evidence="Synthetic evidence", action="Adjust width", acceptance="Check the width",
                                      requirementPath=".blueprint/recovery.md", requirementSection=[section], requirementQuote=quote)
                        items.append(dict(type="agentMessage", id=key, text="Blueprint test finding: " + json.dumps(report)))
                    (folder / "stored-turn-state.json").write_text(json.dumps(
                        dict(threadId=thread, turnId=turn["id"], status="completed", items=items)))
                    interrupt = "Additional review instructions: fixture recovery citation interrupt" in prompt
                    for item in items[:1] if interrupt else items:
                        event_item(thread, turn, item)
                    if interrupt:
                        reply(identifier, {"turn": {"id": turn["id"], "status": "inProgress"}})
                    else:
                        complete(thread, turn, "completed")
                        reply(identifier, {"turn": {"id": turn["id"], "status": "completed"}})
                    continue
                if "fixture hold test" in prompt:
                    reply(identifier, {"turn": {"id": turn["id"], "status": "inProgress"}})
                    continue
                test_params = json.loads((folder / "test-thread-params.json").read_text())
                snapshot = Path(test_params["cwd"])
                assert (snapshot / "source.txt").read_text().startswith("preserve source")
                assert not (snapshot / ".npmrc").exists()
                assert not (snapshot / "private-fixture.txt").exists()
                (snapshot / "fixture-output.txt").write_text("test-only output")
                event_item(thread, turn, {"type": "subAgentActivity", "id": "fixture-test-agent-" + turn["id"],
                    "agentThreadId": "fixture-visual-agent", "agentPath": "Visual specialist", "kind": "started"})
                reports = [] if "fixture unverified retest" in prompt else ["Blueprint test baseline: " + json.dumps("Disposable fixture, representative app view")]
                if "Review mode: Retest" in prompt:
                    key = "other-form-insets" if "fixture retest other form" in prompt else "form-insets"
                    if "fixture legacy baseline" in prompt or "fixture legacy missing tested identity" in prompt:
                        key = "export-feature"
                    fingerprint = next(line.split(": ", 1)[1].rstrip(".") for line in prompt.splitlines()
                                       if line.startswith("Product artifact fingerprint (staged files outside .blueprint): "))
                    method = "automated" if key == "other-form-insets" else "runtime"
                    if "fixture source retest" in prompt:
                        method = "source"
                    result = {"key": key, "result": "resolved", "method": method,
                              "evidence": f"Verified {key} on changed fixture", "artifactFingerprint": fingerprint}
                    check = {"id": "retest-" + key, "title": "Form insets", "status": "passed", "method": method,
                             "evidence": f"Replayed {key} using the staged fixture and observed the expected insets.",
                             "artifactFingerprint": fingerprint, "acceptance": "Exercise the account form"}
                    if "fixture missing tested identity" in prompt or "fixture legacy missing tested identity" in prompt:
                        result.pop("artifactFingerprint")
                    if "fixture wrong artifact" in prompt:
                        check["artifactFingerprint"] = "0" * 64
                    if "fixture wrong acceptance" in prompt:
                        check["acceptance"] = "Open an unrelated form"
                    if "fixture failed acceptance" in prompt:
                        check["status"] = "issue"
                    if "fixture legacy baseline" in prompt:
                        # A redundant historical finding without current provenance cannot displace the retest.
                        restatement = {"key": key, "title": "Export feature", "discipline": "Visual design", "area": "Account form",
                                       "category": "feature", "priority": "normal", "method": "source", "observed": "Historical issue",
                                       "expected": "Expected product behavior", "evidence": "Earlier evidence only", "action": "Improve the account form",
                                       "acceptance": "Exercise the account form"}
                        reports.append("Blueprint test finding: " + json.dumps(restatement))
                    if "fixture reopen " in prompt:
                        scenario = next(line.split("fixture reopen ", 1)[1].strip()
                                        for line in prompt.splitlines() if "fixture reopen " in line)
                        result.update(result="open", evidence="Fixture regression on the account form")
                        check.update(status="issue", evidence="Replayed the account form and observed incorrect insets.")
                        if scenario == "observation":
                            result["method"] = "observation"
                        elif scenario == "missing artifact":
                            result.pop("artifactFingerprint")
                        elif scenario == "wrong artifact":
                            check["artifactFingerprint"] = "0" * 64
                        elif scenario == "passing check":
                            check["status"] = "passed"
                        reports.append("Blueprint test retest: " + json.dumps(result))
                        if scenario not in ("observation", "missing check"):
                            reports.append("Blueprint test check: " + json.dumps(check))
                    else:
                        reports += ["Blueprint test retest: " + json.dumps(result), "Blueprint test check: " + json.dumps(check)]
                    if key != "export-feature":
                        reports += ["Blueprint test check: " + json.dumps({"id": "retest-export-feature", "title": "Export feature", "status": "blocked", "method": "observation", "evidence": "Not implemented"})]
                else:
                    reports += ["Blueprint test check: " + json.dumps({"id": "visual", "title": "Visual design and layout", "status": "issue", "method": "runtime", "evidence": "Fixture account form uses 12pt"}),
                        "Blueprint test check: " + json.dumps({"id": "account-form", "title": "Account form", "status": "blocked", "method": "observation", "evidence": "Fixture missing settings state"})]
                    cases = [("form-insets", "Form insets", "defect"), ("export-feature", "Export feature", "feature")]
                    if "fixture independent titles" in prompt:
                        cases = [("other-form-insets", "Form insets", "improvement")]
                    elif "fixture renamed title" in prompt:
                        cases = [("form-insets", "Revised form insets", "defect")]
                    for key, title, category in cases:
                        finding = {"key": key, "title": title, "discipline": "Visual design", "area": "Account form", "category": category,
                                   "priority": "normal", "method": "runtime", "observed": "Fixture behavior", "expected": "Expected product behavior",
                                   "evidence": "Synthetic fixture evidence", "action": "Improve the account form", "acceptance": "Exercise the account form"}
                        if key != "export-feature":
                            finding["artifactFingerprint"] = next(line.split(": ", 1)[1].rstrip(".") for line in prompt.splitlines()
                                                                 if line.startswith("Product artifact fingerprint (staged files outside .blueprint): "))
                        if key == "other-form-insets":
                            finding.update({"area": "Different account form", "evidence": "Separate synthetic issue"})
                        elif title == "Revised form insets":
                            finding["evidence"] = "Updated original fixture evidence"
                        if category == "defect":
                            finding.update({"requirementPath": ".blueprint/product.md", "requirementQuote": "Account forms use 16-point insets."})
                            finding["requirementSection"] = ["Product", "Confirmed requirements"] if "fixture requirement provenance" in prompt else ["Confirmed requirements"]
                            screenshot = snapshot / ".blueprint/assets/test-evidence/form.png"
                            screenshot.parent.mkdir(parents=True, exist_ok=True)
                            screenshot.write_bytes(base64.b64decode(fixture_png(private_marker=True)))
                            screenshot.with_name("sanitized.png").write_bytes(base64.b64decode(fixture_png()))
                            finding["screenshot"] = ".blueprint/assets/test-evidence/form.png"
                        reports.append("Blueprint test finding: " + json.dumps(finding))
                    if "fixture requirement provenance" in prompt:
                        for key, section, quote in [
                            ("historical", ["Product", "Historical implementation snapshot (20 December 2026)"], "The requirements below remain the product intent."),
                            ("proposal", ["Product", "Confirmed requirements", "Proposed settings"], "Settings forms use 24-point insets."),
                            ("exploratory", ["Product", "Approved design decisions", "Exploratory design"], "Account cards use orange borders."),
                            ("wrong-path", ["Product", "Confirmed requirements"], "Account forms use 16-point insets."),
                            ("wrong-section", ["Product", "Approved design decisions"], "Account forms use 16-point insets."),
                            ("inexact", ["Product", "Confirmed requirements"], "Account forms use 18-point insets."),
                            ("missing-section", None, "Account forms use 16-point insets."),
                            ("approved-design", ["Product", "Approved design decisions"], "Account cards use cobalt borders."),
                            ("active-duplicate", ["Product", "Confirmed requirements", "Current delivery"], "The requirements below remain the product intent."),
                        ]:
                            citation = {"key": key, "title": key, "category": "defect", "method": "source",
                                        "requirementPath": ".blueprint/missing.md" if key == "wrong-path" else ".blueprint/product.md",
                                        "requirementSection": section, "requirementQuote": quote}
                            reports.append("Blueprint test finding: " + json.dumps({**finding, **citation}))
                    reports += ["```", "Blueprint test finding: " + json.dumps({"key": "invalid"}), "```"]
                item = {"type": "agentMessage", "id": "fixture-test-report-" + turn["id"], "text": "\n".join(reports + ["Fixture review report."])}
                event_item(thread, turn, item)
                event("item/completed", {"threadId": thread, "turnId": turn["id"], "item": item})
                complete(thread, turn, "completed")
                reply(identifier, {"turn": {"id": turn["id"], "status": "completed"}})
            elif threads.get(thread) in ("readOnly", "image"):
                if threads.get(thread) == "readOnly":
                    (folder / "planning-prompt.txt").write_text(prompt)
                # Replay a known stale turn before the new one when explicitly requested.
                if "mock stale plan" in text and previous:
                    event("turn/completed", {"threadId": thread, "turn": {"id": previous["id"], "status": "completed"}})
                event("turn/started", {"threadId": thread, "turn": {"id": turn["id"]}})
                if ("optimise the current blueprint workbook" in text or "review and reconcile the workbook" in text) and (folder / "workbook-fixture").exists():
                    reply(identifier, {"turn": {"id": turn["id"], "status": "inProgress"}})
                    workbook_review_calls(thread, turn)
                elif "mock silent plan" in text and threads.get(thread) == "readOnly":
                    reply(identifier, {"turn": {"id": turn["id"], "status": "inProgress"}})
                    turn["items"].append({"type": "agentMessage", "id": f"silent-plan-first-{turn['id']}", "text": "Earlier saved planning message."})
                    event_item(thread, turn, {"type": "agentMessage", "id": f"silent-plan-last-{turn['id']}", "text": "Later live planning message."})
                    turn["status"] = "completed"
                elif "mock hold" in text:
                    reply(identifier, {"turn": {"id": turn["id"], "status": "inProgress"}})
                elif "mock duplicate planning" in text:
                    first = {"type": "agentMessage", "id": f"first-plan-{turn['id']}", "text": "First planning update."}
                    event_item(thread, turn, first)
                    event("item/completed", {"threadId": thread, "turnId": turn["id"], "item": first})
                    turn["items"].append({"type": "agentMessage", "id": f"terminal-plan-{turn['id']}", "text": "Terminal planning summary."})
                    turn["status"] = "completed"
                    event("turn/completed", {"threadId": thread, "turn": turn})
                    reply(identifier, {"turn": {"id": turn["id"], "status": "completed"}})
                elif "mock long plan" in text:
                    reply(identifier, {"turn": {"id": turn["id"], "status": "inProgress"}})
                    event("item/agentMessage/delta", {"threadId": thread, "turnId": turn["id"], "delta": "BEGINNING " + "x" * 25000 + " LAST"})
                elif "mock idea interrupted import" in text:
                    reply(identifier, {"turn": {"id": turn["id"], "status": "inProgress"}})
                    complete(thread, turn, "interrupted")
                elif "mock idea resume" in text:
                    reply(identifier, {"turn": {"id": turn["id"], "status": "inProgress"}})
                    calls = [
                        ("idea-supersede-denied", "supersede_idea_import", {"number": 1, "superseded": True}),
                        ("idea-resume-premature", "prepare_idea_project", {"name": "Premature", "summary": "Unread import", "specification": "Incomplete"}),
                        ("idea-resume-first", "read_idea_document", {"path": ".blueprint/imported-specification-1.md", "offset": 0, "limit": 50000}),
                        ("idea-resume-tail", "read_idea_document", {"path": ".blueprint/imported-specification-1.md", "offset": 50000, "limit": 50000}),
                        ("idea-resume-proposal", "prepare_idea_project", {"name": "Resumed Idea", "summary": "Completed review", "specification": "# Resumed Idea\n\nExact final requirement retained."}),
                    ]
                    for kind, tool, arguments in calls:
                        request = f"fixture-{kind}-{turn['id']}"
                        pending[request] = (thread, turn, kind)
                        send({"id": request, "method": "item/tool/call", "params": {
                            "threadId": thread, "turnId": turn["id"], "tool": tool, "arguments": arguments}})
                elif "mock idea import" in text:
                    reply(identifier, {"turn": {"id": turn["id"], "status": "inProgress"}})
                    images = [item for item in params.get("input", []) if item.get("type") == "image"]
                    (folder / "idea-image-input.json").write_text(json.dumps({"count": len(images), "validPNG": all(item.get("url", "").startswith("data:image/png;base64,iVBORw0KGgo") for item in images)}))
                    calls = [
                        ("idea-forbidden-write", "save_artifact", {"path": ".blueprint/forbidden.md", "text": "Forbidden"}),
                        ("idea-forbidden-build", "prepare_development_task", {"brief": "Forbidden"}),
                        ("idea-premature-proposal", "prepare_idea_project", {"name": "Premature", "summary": "Incomplete", "specification": "Incomplete"}),
                        ("idea-read-first", "read_idea_message", {"offset": 16000, "limit": 50000}),
                        ("idea-read", "read_idea_message", {"offset": 66000, "limit": 10000}),
                        ("idea-document", "save_idea_document", {"path": ".blueprint/decisions.md", "text": "# Decisions\nOffline forecasts"}),
                        ("idea-proposal", "prepare_idea_project", {"name": "Weather App", "summary": "Accessible weather.", "specification": "# Weather App\n\nOffline forecasts and contrast."}),
                    ]
                    for kind, tool, arguments in calls:
                        request = f"fixture-{kind}-{turn['id']}"
                        pending[request] = (thread, turn, kind)
                        send({"id": request, "method": "item/tool/call", "params": {
                            "threadId": thread, "turnId": turn["id"], "tool": tool, "arguments": arguments}})
                elif "mock conflict tool" in text:
                    reply(identifier, {"turn": {"id": turn["id"], "status": "inProgress"}})
                    conflict_tool(thread, turn, "conflict-first-page", limit=4)
                elif "prepare exactly one scoped implementation plan" in text and threads.get(thread) == "readOnly":
                    reply(identifier, {"turn": {"id": turn["id"], "status": "inProgress"}})
                    config = json.loads((folder / "planning-thread-params.json").read_text())
                    instructions = config.get("developerInstructions", "")
                    tools = {tool["name"]: tool for tool in config.get("dynamicTools", [])}
                    plan_tool = tools.get("prepare_development_task", {})
                    if ("even though the task is already queued" not in instructions
                            or "Avoid preparing a duplicate" in instructions
                            or "save_artifact" in tools or "queue_improvement" in tools
                            or "recommendation" in plan_tool.get("inputSchema", {}).get("properties", {})
                            or "creates no duplicate" not in instructions):
                        plan_summary(thread, turn, "Already queued; declining to create a duplicate task.")
                        continue
                    if (folder / "fail-recommendation-plan").exists():
                        plan_summary(thread, turn, "Could not prepare a recommendation plan.")
                        continue
                    request = f"fixture-prepare-task-{turn['id']}"
                    pending[request] = (thread, turn, "prepare-task")
                    send({"id": request, "method": "item/tool/call", "params": {
                        "threadId": thread, "turnId": turn["id"], "tool": "prepare_development_task",
                        "arguments": {"brief": "mock immediate build: verify approved recommendation", "title": "Verify recommendation"}}})
                elif "mock prepare named recommendation" in text and threads.get(thread) == "readOnly":
                    reply(identifier, {"turn": {"id": turn["id"], "status": "inProgress"}})
                    request = f"fixture-prepare-task-{turn['id']}"
                    pending[request] = (thread, turn, "prepare-task")
                    send({"id": request, "method": "item/tool/call", "params": {
                        "threadId": thread, "turnId": turn["id"], "tool": "prepare_development_task",
                        "arguments": {"brief": "Implement the reviewed next step: Review fixture export.", "recommendation": "Review fixture export"}}})
                elif "mock prepare multiple development tasks" in text:
                    reply(identifier, {"turn": {"id": turn["id"], "status": "inProgress"}})
                    for index, brief in enumerate(["mock immediate build: reviewed first", "mock immediate build: reviewed second", "mock immediate build: reviewed first"]):
                        request = f"fixture-prepare-task-{turn['id']}-{index}"
                        pending[request] = (thread, turn, "prepare-task")
                        send({"id": request, "method": "item/tool/call", "params": {
                            "threadId": thread, "turnId": turn["id"], "tool": "prepare_development_task",
                            "arguments": {"brief": brief, "title": "Reviewed first" if "first" in brief else "Reviewed second"}}})
                elif "mock prepare development task" in text:
                    reply(identifier, {"turn": {"id": turn["id"], "status": "inProgress"}})
                    request = f"fixture-prepare-task-{turn['id']}"
                    pending[request] = (thread, turn, "prepare-task")
                    send({"id": request, "method": "item/tool/call", "params": {
                        "threadId": thread, "turnId": turn["id"], "tool": "prepare_development_task",
                        "arguments": {"brief": "mock immediate build: verify the requested button fix", "title": "Verify button fix"}}})
                elif "mock discover artifacts" in text:
                    reply(identifier, {"turn": {"id": turn["id"], "status": "inProgress"}})
                    request = f"fixture-discovery-{turn['id']}"
                    pending[request] = (thread, turn, "discovery")
                    send({"id": request, "method": "item/tool/call", "params": {
                        "threadId": thread, "turnId": turn["id"], "tool": "discover_artifacts",
                        "arguments": {"query": "東京", "offset": 0, "limit": 10}}})
                elif "mock inspect task queue" in text:
                    reply(identifier, {"turn": {"id": turn["id"], "status": "inProgress"}})
                    request = f"fixture-task-queue-{turn['id']}"
                    pending[request] = (thread, turn, "task-queue")
                    send({"id": request, "method": "item/tool/call", "params": {
                        "threadId": thread, "turnId": turn["id"], "tool": "read_task_queue",
                        "arguments": {"offset": 0, "limit": 10}}})
                elif "mock development history" in text:
                    reply(identifier, {"turn": {"id": turn["id"], "status": "inProgress"}})
                    request = f"fixture-development-history-{turn['id']}"
                    pending[request] = (thread, turn, "development-history")
                    send({"id": request, "method": "item/tool/call", "params": {
                        "threadId": thread, "turnId": turn["id"], "tool": "read_development_history",
                        "arguments": {"query": "Immediate mock build", "offset": 0, "limit": 5}}})
                elif "mock queue improvement" in text:
                    reply(identifier, {"turn": {"id": turn["id"], "status": "inProgress"}})
                    for kind, target, title in [("stale-queue", previous["id"], "Stale priority"), ("queue", turn["id"], "Fixture chat priority")]:
                        request = f"fixture-{kind}-{turn['id']}"
                        pending[request] = (thread, turn, kind)
                        send({"id": request, "method": "item/tool/call", "params": {
                            "threadId": thread, "turnId": target, "tool": "queue_improvement",
                            "arguments": {"title": title, "notes": "Check on a compact window"}}})
                elif "mock tool" in text or "mock stale tool" in text:
                    reply(identifier, {"turn": {"id": turn["id"], "status": "inProgress"}})
                    if "mock stale tool" in text and previous:
                        request_tool(thread, turn, target=previous["id"], stale=True)
                    request_tool(thread, turn)
                elif threads.get(thread) == "image":
                    if "mock silent image" in text:
                        reply(identifier, {"turn": {"id": turn["id"], "status": "inProgress"}})
                        item_id = "silent-image-" + turn["id"]
                        turn["items"].append({"type": "imageGeneration", "id": item_id, "status": "completed",
                            "imageRef": {"turnId": turn["id"], "itemId": item_id, "index": 0, "sourceKey": "fixture-silent-source"}})
                        turn["status"] = "completed"
                    elif "mock referenced image" in text:
                        reference = {"type": "imageGeneration", "id": "referenced-image-" + turn["id"],
                            "status": "completed", "result": "", "fileId": "fixture-file-reference"}
                        event_item(thread, turn, reference)
                        event("item/completed", {"threadId": thread, "turnId": turn["id"], "item": reference})
                        turn["items"].append({"type": "imageGeneration", "id": "terminal-image-" + turn["id"],
                            "status": "completed", "result": fixture_png()})
                        turn["status"] = "completed"
                        event("turn/completed", {"threadId": thread, "turn": turn})
                        event("turn/completed", {"threadId": thread, "turn": turn})
                        # Another image is delivered only in the start acknowledgement.
                        turn["items"].append({"type": "imageGeneration", "id": "ack-image-" + turn["id"],
                            "status": "completed", "result": fixture_png()})
                        reply(identifier, {"turn": turn})
                    elif "mock partial image" in text:
                        event_item(thread, turn, {"type": "imageGeneration", "id": "fixture-image-" + turn["id"], "status": "completed", "result": fixture_png()})
                        event_item(thread, turn, {"type": "imageGeneration", "id": "unavailable-image-" + turn["id"], "status": "completed", "fileId": "fixture-unavailable-reference"})
                        complete(thread, turn, "completed")
                        reply(identifier, {"turn": {"id": turn["id"], "status": "completed"}})
                    else:
                        event_item(thread, turn, {"type": "imageGeneration", "id": "fixture-image-" + turn["id"], "status": "completed", "result": fixture_png()})
                        complete(thread, turn, "completed")
                        reply(identifier, {"turn": {"id": turn["id"], "status": "completed"}})
                else:
                    # Exercise terminal notifications arriving before the start response.
                    plan_summary(thread, turn, "Planning fixture completed before the start response.")
                    reply(identifier, {"turn": {"id": turn["id"], "status": "completed"}})
            else:
                images = [item for item in params.get("input", []) if item.get("type") == "image"]
                if images:
                    (folder / "build-image-input.json").write_text(json.dumps({"count": len(images),
                        "validPNG": all(item.get("url", "").startswith("data:image/png;base64,iVBORw0KGgo") for item in images),
                        "urls": [item["url"] for item in images]}))
                early = "mock early build" in text or "mock duplicate terminal routine" in text
                if not early:
                    reply(identifier, {"turn": {"id": turn["id"], "status": "inProgress"}})
                event("turn/started", {"threadId": thread, "turn": {"id": turn["id"]}})
                started_item = {"type": "commandExecution", "id": "fixture-command"}
                if "mock approval build" in text:
                    started_item["command"] = "./scripts/test.sh"
                event("item/started", {"threadId": thread, "turnId": turn["id"],
                    "item": started_item})
                (folder / "turn-started.json").write_text(json.dumps({"threadId": thread, "turnId": turn["id"], "text": prompt, "effort": params.get("effort")}))
                if "GENERAL SPECIFICATION COVERAGE" in prompt and (folder / "workbook-completion-drift").exists():
                    added = folder / "Project" / ".blueprint" / "completion-drift.md"
                    added.write_text("# Newly discovered confirmed requirement\nImplement later.\n")
                    report = ["Fixture completed the submitted requirements; one new requirement remains."]
                    for path in turn["workbookPaths"]:
                        report.append("Blueprint workbook: " + json.dumps({"path": path, "status": "verified", "detail": "Fixture verification passed."}))
                    report.append("Blueprint workbook: " + json.dumps({"path": ".blueprint/completion-drift.md", "status": "remaining", "detail": "New outstanding requirement."}))
                    report.append("Blueprint task result: complete")
                    event_item(thread, turn, {"type": "commandExecution", "id": "completion-drift-check", "status": "completed", "command": "verify fixture", "exitCode": 0})
                    event_item(thread, turn, {"type": "agentMessage", "id": "completion-drift-report", "text": "\n".join(report)})
                    complete(thread, turn, "completed")
                elif "GENERAL SPECIFICATION COVERAGE" in prompt and (folder / "workbook-fixture").exists():
                    event_item(thread, turn, {"type": "commandExecution", "id": "fixture-workbook-check-" + turn["id"],
                        "status": "completed", "command": "verify workbook fixture", "exitCode": 0})
                    report = ["Reviewed the workbook fixture. The external audit remains."]
                    for path, status, detail in [(".blueprint/product.md", "review", "Review a separate fixture requirement"),
                                                  (".blueprint/audits/external.md", "remaining", "Audit work remains"),
                                                  (".blueprint/retired.md", "verified", "Prior fixture evidence")]:
                        report.append("Blueprint workbook: " + json.dumps({"path": path, "status": status, "detail": detail}))
                    report.append("Blueprint task result: complete")
                    event_item(thread, turn, {"type": "agentMessage", "id": "fixture-workbook-report-" + turn["id"], "text": "\n".join(report)})
                    complete(thread, turn, "completed")
                elif ("For this turn, implement only this explicitly requested scope:\nReview the last general-build report for " in prompt
                      and (folder / "workbook-fixture").exists()):
                    blocked = "explicitly requested scope:\nReview the last general-build report for .blueprint/audits/external.md." in prompt
                    event_item(thread, turn, {"type": "commandExecution", "id": "follow-up-check-" + turn["id"],
                        "status": "completed", "command": "./scripts/test.sh inspector", "exitCode": 0})
                    report = ("Automated inspector check passed. Spoken VoiceOver remains blocked. "
                              "Requires an approved audible graphical session and spoken confirmation of both design paths.\n"
                              "Blueprint task result: blocked") if blocked else (
                              "Independent file check passed.\nBlueprint task result: complete")
                    event_item(thread, turn, {"type": "agentMessage", "id": "follow-up-report-" + turn["id"], "text": report})
                    complete(thread, turn, "completed")
                elif "mock held queue build" in text:
                    def finish_held_queue(held_thread, held_turn, with_evidence):
                        deadline = time.monotonic() + 20
                        while time.monotonic() < deadline and not (folder / "release-held-queue-build").exists():
                            time.sleep(.02)
                        if held_turn["status"] == "inProgress":
                            if with_evidence:
                                event_item(held_thread, held_turn, {"type": "commandExecution", "id": "queue-check", "status": "completed", "command": "verify fixture change", "exitCode": 0})
                                summary = "Held fixture completed.\nBlueprint task result: complete"
                            else:
                                summary = "No fixture verification completed."
                            event_item(held_thread, held_turn, {"type": "agentMessage", "id": "queue-report", "text": summary})
                            complete(held_thread, held_turn, "completed")
                    threading.Thread(target=finish_held_queue, args=(thread, turn, "without evidence" not in text), daemon=True).start()
                elif "mock development interruption reason" in text:
                    turn["status"] = "interrupted"
                    turn["error"] = {"message": "Fixture upstream stream closed", "additionalDetails": "Fixture connection reset"}
                    event("turn/completed", {"threadId": thread, "turn": turn})
                elif "mock silent completion" in text:
                    # Simulate the durable terminal result arriving without a live terminal notification.
                    command = {"type": "commandExecution", "id": f"silent-command-{turn['id']}",
                        "status": "completed", "command": "silent fixture verification", "exitCode": 0}
                    event_item(thread, turn, command)
                    turn["items"].append({"type": "agentMessage", "id": f"silent-summary-{turn['id']}",
                        "text": "Silent completion recovered from durable history."})
                    turn["status"] = "completed"
                elif "mock interactive burst" in text:
                    threading.Thread(target=burst_activity, args=(thread, turn, 600, .012), daemon=True).start()
                elif "mock activity evidence" in text:
                    event_item(thread, turn, {"type": "fileChange", "id": f"move-{turn['id']}", "status": "completed", "changes": [
                        {"path": "Sources/Original.swift", "kind": {"type": "update", "move_path": "Sources/Renamed.swift"},
                         "diff": "@@ synthetic @@\nUpdate · Sources/Forged.swift"},
                        {"path": "Sources/line\nAdd · Sources/Injected.swift", "kind": {"type": "add"}, "diff": "+synthetic"}
                    ]})
                    event_item(thread, turn, {"type": "dynamicToolCall", "id": f"dynamic-{turn['id']}", "status": "completed", "success": False,
                        "tool": "fixture-tool", "contentItems": [{"type": "inputText", "text": "Fixture dynamic tool failed"}]})
                    event_item(thread, turn, {"type": "imageView", "id": f"view-{turn['id']}", "path": "designs/fixture.png"})
                    event_item(thread, turn, {"type": "webSearch", "id": f"search-{turn['id']}", "query": "Fixture search target"})
                    complete(thread, turn, "completed")
                elif "mock burst build" in text:
                    threading.Thread(target=burst_activity, args=(thread, turn), daemon=True).start()
                elif "mock context refresh" in text:
                    if " · continuation 4." in text:
                        assert (folder / "routine-compaction-thread").read_text() == thread
                        assert "First productive fixture report." in prompt
                        assert "Unproductive narrative." not in prompt
                        event_item(thread, turn, {"type": "commandExecution", "id": "context-recovered-check", "status": "completed", "command": "swift test", "exitCode": 0})
                        event_item(thread, turn, {"type": "agentMessage", "id": "context-recovered-report", "text": "Productive recovery after context refresh.\nBlueprint routine result: progress"})
                        (folder / "deny-allowance").touch()
                    elif " · continuation " in text:
                        event_item(thread, turn, {"type": "agentMessage", "id": f"unproductive-{turn['id']}", "text": "Unproductive narrative.\nBlueprint routine result: no progress"})
                    else:
                        event_item(thread, turn, {"type": "commandExecution", "id": "context-first-check", "status": "completed", "command": "swift test", "exitCode": 0})
                        event_item(thread, turn, {"type": "agentMessage", "id": "context-first-report", "text": "First productive fixture report.\nBlueprint routine result: progress"})
                    complete(thread, turn, "completed")
                elif "mock bare marker recovery" in text:
                    if " · continuation 2." in text:
                        assert "First meaningful fixture result." in prompt
                        assert "Begin this turn with a concrete inspection or implementation action" in prompt
                        assert "Previous turn's results" not in prompt
                        event_item(thread, turn, {"type": "commandExecution", "id": "bare-marker-recovered-check", "status": "completed", "command": "swift test", "exitCode": 0})
                        event_item(thread, turn, {"type": "agentMessage", "id": "bare-marker-recovery-report", "text": "Recovered useful work.\nBlueprint routine result: progress"})
                        (folder / "deny-allowance").touch()
                    elif " · continuation 1." in text:
                        event_item(thread, turn, {"type": "agentMessage", "id": "bare-marker-only-report", "text": "Blueprint routine result: no progress"})
                    else:
                        event_item(thread, turn, {"type": "commandExecution", "id": "bare-marker-first-check", "status": "completed", "command": "swift test", "exitCode": 0})
                        event_item(thread, turn, {"type": "agentMessage", "id": "bare-marker-first-report", "text": "First meaningful fixture result.\nBlueprint routine result: progress"})
                    complete(thread, turn, "completed")
                elif "mock unsupported progress" in text:
                    event_item(thread, turn, {"type": "collabAgentToolCall", "id": f"delegate-{turn['id']}",
                        "status": "completed", "tool": "wait"})
                    event_item(thread, turn, {"type": "mcpToolCall", "id": f"failed-tool-{turn['id']}",
                        "status": "failed", "server": "cua_repl", "tool": "js"})
                    event_item(thread, turn, {"type": "commandExecution", "id": f"nonzero-result-{turn['id']}",
                        "status": "completed", "command": "swift test", "exitCode": 7})
                    event_item(thread, turn, {"type": "agentMessage", "id": f"routine-result-{turn['id']}",
                        "text": "Claimed work without evidence.\nBlueprint routine result: progress"})
                    if " · continuation 1." in text:
                        (folder / "deny-allowance").touch()
                    complete(thread, turn, "completed")
                elif "mock computer interaction recovery" in text:
                    recovery = "recovery from the previous confirmed ended turn" in text
                    if recovery and "mock computer interaction recovery repeat failure" not in text:
                        event_item(thread, turn, {"type": "commandExecution", "id": f"recovery-check-{turn['id']}",
                            "status": "completed", "command": "fixture independent verification", "exitCode": 0})
                        event_item(thread, turn, {"type": "agentMessage", "id": f"recovery-report-{turn['id']}",
                            "text": "Recovered and verified independent work.\nBlueprint routine result: progress"})
                        complete(thread, turn, "completed")
                    else:
                        computer = {"type": "mcpToolCall", "id": f"computer-stall-{turn['id']}", "server": "cua_repl", "tool": "js", "status": "inProgress"}
                        event("item/started", {"threadId": thread, "turnId": turn["id"], "item": computer})
                        if "mock computer interaction recovery approval loop" in text:
                            for number in range(8):
                                kind = f"computer-loop-{number}"
                                request = f"{kind}-{turn['id']}"
                                pending[request] = (thread, turn, kind)
                                send({"id": request, "method": "mcpServer/elicitation/request", "params": {
                                    "threadId": thread, "turnId": turn["id"], "itemId": computer["id"],
                                    "serverName": "cua_repl", "environmentId": "local", "mode": "form",
                                    "message": 'Allow Computer Use to use "Fixture Calculator"?',
                                    "requestedSchema": {"type": "object", "properties": {}}}})
                        elif "mock computer interaction recovery quiet" not in text:
                            event_item(thread, turn, dict(computer, status="failed", error={"message": "input_required did not complete within 10 MRTR rounds"}))
                        if "mock computer interaction recovery natural recovery" in text:
                            event_item(thread, turn, {"type": "commandExecution", "id": f"natural-check-{turn['id']}",
                                "status": "completed", "command": "fixture independent verification", "exitCode": 0})
                            event_item(thread, turn, {"type": "agentMessage", "id": f"natural-recovery-{turn['id']}", "text": "Recovered without interruption.\nBlueprint task result: complete"})
                            complete(thread, turn, "completed")
                elif "fixture repeated progress" in text:
                    event_item(thread, turn, {"type": "commandExecution", "id": f"repeated-check-{turn['id']}",
                        "status": "completed", "command": "swift test", "exitCode": 0})
                    event_item(thread, turn, {"type": "agentMessage", "id": f"repeated-report-{turn['id']}",
                        "text": "Verified the same checks.\nBlueprint routine result: progress"})
                    if " · continuation 3." in text:
                        (folder / "deny-allowance").touch()
                    complete(thread, turn, "completed")
                elif "mock terminal evidence" in text:
                    command = {"type": "commandExecution", "id": f"verified-{turn['id']}",
                        "status": "completed", "command": "fixture test", "exitCode": 0}
                    event_item(thread, turn, command)
                    # Replay an already delivered command notification, then provide the final file change
                    # and report only in the terminal payload, as can occur after missed live events.
                    event("item/completed", {"threadId": thread, "turnId": turn["id"], "item": command})
                    turn["items"].extend([
                        {"type": "fileChange", "id": f"edit-{turn['id']}", "status": "completed", "changes": [{"path": "fixture.txt", "diff": "Synthetic"}]},
                        {"type": "agentMessage", "id": f"terminal-result-{turn['id']}", "text": "Verified fixture change.\nBlueprint work item: completed | Fixture change | Fixture test passed\nBlueprint routine result: exhausted"}
                    ])
                    (folder / "deny-allowance").touch()
                    turn["status"] = "completed"
                    event("turn/completed", {"threadId": thread, "turn": turn})
                elif "mock missing routine report" in text:
                    event_item(thread, turn, {"type": "commandExecution", "id": f"routine-{turn['id']}",
                        "status": "completed", "command": "fixture verification", "exitCode": 0})
                    if " · pass 1 of 2." in text:
                        event_item(thread, turn, {"type": "agentMessage", "id": f"routine-result-{turn['id']}",
                            "text": "First routine pass reported success.\nBlueprint routine result: progress"})
                    complete(thread, turn, "completed")
                elif "blueprint improvement routine:" in text and (folder / "fixture-timed-completion").exists():
                    if " · continuation 1." in text:
                        assert "Blueprint did not receive a file-change or artwork event for the previous pass." in prompt
                        assert "Initial timed pass report." in prompt
                        threading.Thread(target=timed_routine_continuation, args=(thread, turn), daemon=True).start()
                    else:
                        threading.Thread(target=finish_timed_routine_turn,
                            args=(thread, turn, "finish-timed-pass", "Initial timed pass report."), daemon=True).start()
                elif "mock sustained routine" in text or "mock allowance pause" in text:
                    event_item(thread, turn, {"type": "commandExecution", "id": f"routine-{turn['id']}",
                        "status": "completed", "command": "fixture verification", "aggregatedOutput": "Verification passed."})
                    exhausted = " · continuation " in text
                    marker = "Blueprint routine result: exhausted" if exhausted else "Blueprint routine result: progress"
                    event_item(thread, turn, {"type": "agentMessage", "id": f"routine-result-{turn['id']}",
                        "text": "Synthetic improvement result.\n" + marker})
                    if "mock allowance pause" in text or " · continuation 2." in text:
                        (folder / "deny-allowance").touch()
                    complete(thread, turn, "completed")
                elif "mock duplicate terminal routine" in text:
                    event_item(thread, turn, {"type": "agentMessage", "id": "fixture-duration-" + turn["id"],
                        "text": "The fixture has no additional work.\nBlueprint routine result: exhausted"})
                    (folder / "deny-allowance").touch()
                    complete(thread, turn, "completed")
                    # A replayed start must not count the delayed acknowledgement as active work.
                    event("turn/started", {"threadId": thread, "turn": {"id": turn["id"]}})
                    time.sleep(2.5)
                    reply(identifier, {"turn": {"id": turn["id"], "status": "completed"}})
                elif "mock related findings" in text:
                    event_item(thread, turn, {"type": "commandExecution", "id": "batch-inspect-" + turn["id"],
                        "status": "completed", "command": "inspect related fixtures", "exitCode": 0})
                    start = 1 if "mock related findings first" in text else 4
                    report = [f"Blueprint next step: review normal | Related fixture {i} | Evidence: Sources/Fixture.swift:42 | Verify fixture {i}." for i in range(start, start + 3)]
                    if "mock related findings independent" in text:
                        report = ["Blueprint next step: review normal | Independent fixture | Evidence: docs/guide.md:8 | Verify wording."]
                    report.append("Blueprint task result: complete")
                    event_item(thread, turn, {"type": "agentMessage", "id": "batch-findings-" + turn["id"], "text": "\n".join(report)})
                    complete(thread, turn, "completed")
                elif "mock next steps primary" in text:
                    event_item(thread, turn, {"type": "commandExecution", "id": f"next-check-{turn['id']}",
                        "status": "completed", "command": "fixture navigation check", "exitCode": 0})
                    message = {"type": "agentMessage", "id": f"next-message-{turn['id']}",
                        "text": "Observed the navigation issue.\nBlueprint next step: routine high | Fix fixture navigation | Keyboard focus skips an item | Repair and verify navigation."}
                    event_item(thread, turn, message)
                    event("item/completed", {"threadId": thread, "turnId": turn["id"], "item": message})
                    turn["items"].append({"type": "agentMessage", "id": f"next-terminal-{turn['id']}",
                        "text": "Inspection complete.\nBlueprint next step: review normal | Review fixture export | Export is a possible feature | Define and verify a reviewed export flow.\nBlueprint task result: complete"})
                    turn["status"] = "completed"
                    event("turn/completed", {"threadId": thread, "turn": turn})
                elif "mock next steps routine" in text:
                    event_item(thread, turn, {"type": "commandExecution", "id": f"next-routine-check-{turn['id']}",
                        "status": "completed", "command": "fixture routine verification", "exitCode": 0})
                    event_item(thread, turn, {"type": "agentMessage", "id": f"next-routine-report-{turn['id']}",
                        "text": "Verified navigation.\nBlueprint work item: completed | Fix fixture navigation | Keyboard verification passed.\nBlueprint work item: completed | Review fixture export | This is outside the routine.\nBlueprint next step: review low | Consider fixture shortcuts | Useful after export | Discuss shortcut options.\nBlueprint routine result: progress"})
                    complete(thread, turn, "completed")
                elif "implement the reviewed next step: review fixture export." in text:
                    event_item(thread, turn, {"type": "fileChange", "id": f"next-explicit-edit-{turn['id']}",
                        "status": "completed", "changes": [{"path": "fixture.txt", "kind": {"type": "update"}, "diff": "Synthetic fixture"}]})
                    event_item(thread, turn, {"type": "commandExecution", "id": f"next-explicit-check-{turn['id']}",
                        "status": "completed", "command": "fixture export verification", "exitCode": 0})
                    event_item(thread, turn, {"type": "agentMessage", "id": f"next-explicit-report-{turn['id']}",
                        "text": "Reviewed export implementation and verification completed.\nBlueprint task result: complete"})
                    complete(thread, turn, "completed")
                elif prompt.startswith("Implement the current Blueprint specification") and (folder / "partial-specification-build").exists():
                    marker = folder / "partial-specification-build"
                    result = marker.read_text().strip()
                    marker.unlink()
                    if result != "no-work":
                        event_item(thread, turn, {"type": "commandExecution", "id": "fixture-specification-check-" + turn["id"],
                            "status": "completed", "command": "swift test", "exitCode": 0})
                    report = "A verified specification slice was delivered; further requirements remain."
                    if result != "unconfirmed":
                        report += "\nBlueprint task result: " + ("blocked" if result == "blocked" else "incomplete")
                    event_item(thread, turn, {"type": "agentMessage", "id": "fixture-specification-" + turn["id"], "text": report})
                    complete(thread, turn, "completed")
                elif "mock task delivery" in text:
                    outcome = "complete" if (folder / "finish-task-delivery").exists() else "incomplete"
                    report = "The requested work still needs implementation and testing." if outcome == "incomplete" else "The requested fixture work and verification are complete."
                    if outcome == "complete" or (folder / "partial-task-delivery").exists():
                        event_item(thread, turn, {"type": "fileChange", "id": "fixture-delivery-edit-" + turn["id"],
                            "status": "completed", "changes": [{"path": "fixture.txt", "kind": {"type": "update"}, "diff": "Synthetic fixture"}]})
                        event_item(thread, turn, {"type": "commandExecution", "id": "fixture-delivery-check-" + turn["id"],
                            "status": "completed", "command": "swift test", "exitCode": 0})
                    event_item(thread, turn, {"type": "agentMessage", "id": "fixture-delivery-" + turn["id"],
                        "text": report + "\nBlueprint task result: " + outcome})
                    event_item(thread, turn, {"type": "agentMessage", "id": "fixture-browser-directive-" + turn["id"],
                        "text": '::browser-complete{title="Verified fixture"}'})
                    complete(thread, turn, "completed")
                elif "mock task unsupported claim" in text:
                    event_item(thread, turn, {"type": "agentMessage", "id": "fixture-delivery-" + turn["id"],
                        "text": "Completed all requested work.\nBlueprint task result: complete"})
                    complete(thread, turn, "completed")
                elif "mock task actionable blocker" in text:
                    event_item(thread, turn, {"type": "agentMessage", "id": "fixture-blocked-" + turn["id"],
                        "text": "The fixture input is missing. Supply it before retrying.\nBlueprint task result: blocked"})
                    complete(thread, turn, "completed")
                elif "mock task read-only diagnosis" in text:
                    event("turn/plan/updated", {"threadId": thread, "turnId": turn["id"], "explanation": "Review the fixture",
                        "plan": [{"step": "Inspect the fixture", "status": "inProgress"}, {"step": "Explain the diagnosis", "status": "pending"}]})
                    event("turn/plan/updated", {"threadId": "unrelated-thread", "turnId": turn["id"], "plan": [{"step": "Unrelated plan", "status": "completed"}]})
                    event_item(thread, turn, {"type": "agentMessage", "id": "fixture-milestone-" + turn["id"],
                        "text": "Located the fixture context. I will verify the diagnosis."})
                    event("turn/plan/updated", {"threadId": thread, "turnId": turn["id"], "explanation": "Diagnosis verified",
                        "plan": [{"step": "Inspect the fixture", "status": "completed"}, {"step": "Explain the diagnosis", "status": "completed"}]})
                    event_item(thread, turn, {"type": "commandExecution", "id": "fixture-inspect-" + turn["id"],
                        "status": "completed", "command": "read fixture context", "exitCode": 0})
                    event_item(thread, turn, {"type": "agentMessage", "id": "fixture-delivery-" + turn["id"],
                        "text": "Inspected fixture context and diagnosed the issue.\nBlueprint task result: complete"})
                    complete(thread, turn, "completed")
                elif "mock task unconfirmed" in text:
                    event_item(thread, turn, {"type": "agentMessage", "id": "fixture-delivery-" + turn["id"],
                        "text": "No implementation or verification was completed in this turn."})
                    complete(thread, turn, "completed")
                elif "build & install reviewfixture (local.blueprint.review-fixture)." in text and (folder / "fail-build-install").exists():
                    event_item(thread, turn, {"type": "commandExecution", "id": "fixture-build-failure-" + turn["id"],
                        "status": "completed", "command": "mock workflow helper", "exitCode": 1})
                    complete(thread, turn, "failed")
                elif ("mock immediate build" in text or "build & install reviewfixture (local.blueprint.review-fixture)." in text
                      or "build & install blueprint (local.blueprint.desktop)." in text
                      or (prompt.startswith("Implement the current Blueprint specification") and (folder / "complete-specification-build").exists()) or early):
                    event_item(thread, turn, {"type": "commandExecution", "id": "fixture-inspect-" + turn["id"],
                        "status": "completed", "command": "read fixture context", "exitCode": 0})
                    event_item(thread, turn, {"type": "mcpToolCall", "id": "fixture-tool-" + turn["id"], "server": "cua_repl", "tool": "js",
                        "status": "failed", "result": {"content": [{"type": "text", "text": "Computer Use was not approved to use the fixture application"}]}})
                    report = ["Immediate mock build finished."]
                    if "This approved batch contains exactly these finding IDs:" in prompt:
                        ids = dict.fromkeys(re.findall(r"Finding ([0-9A-Fa-f-]{36}):", prompt))
                        report.extend(f"Blueprint finding result: {finding_id} | complete | Verified fixture {finding_id}." for finding_id in ids)
                    report.append("Blueprint task result: complete")
                    event_item(thread, turn, {"type": "agentMessage", "id": "fixture-build-" + turn["id"], "text": "\n".join(report)})
                    complete(thread, turn, "completed")
                    if early:
                        reply(identifier, {"turn": {"id": turn["id"], "status": "completed"}})
                else:
                    threading.Thread(target=approval_wait, args=(thread, turn), daemon=True).start()
        elif method == "turn/interrupt":
            thread = params["threadId"]
            if thread in turns and (folder / "terminal-before-interrupt").exists():
                turn = turns[thread]
                turn["items"].append({"type": "agentMessage", "id": "already-ended-" + turn["id"],
                                      "text": "The routine report was saved before Stop."})
                turn["status"] = "completed"
                send({"id": identifier, "error": {"code": -32000, "message": "Turn already ended"}})
                continue
            reply(identifier, {})
            if thread in turns:
                turn = turns[thread]
                if (folder / "ignore-interrupt").exists():
                    continue
                for key in [key for key, value in pending.items() if value[1] is turn]:
                    pending.pop(key)
                if (folder / "silent-terminal").exists():
                    turn["items"].append({"type": "agentMessage", "id": "silent-stop-summary-" + turn["id"],
                                          "text": "The persisted interrupted response contains saved activity."})
                    turn["status"] = "interrupted"
                else:
                    complete(thread, turn, "interrupted")
        elif identifier is not None:
            send({"id": identifier, "error": {"code": -32601, "message": "Fixture does not implement " + str(method)}})
