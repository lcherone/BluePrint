"""Compare managed Codex token usage on equivalent isolated planning tasks."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import os

from relay_client import ProtocolProcess, confirmed_planning_thread, confirmed_development_thread, require_managed_usage

# Synthetic, disposable records with meaningful first and last values.
RECORDS = "\n".join(f"Record {n:05d}: category {n % 19}; value {n * 17}; state active." for n in range(1800))
STATE = "\n".join(f"Requirement {n}: preserve existing behavior and verify feature {n}." for n in range(100))
CONFIG = {"model_auto_compact_token_limit": 96000, "tool_output_token_limit": 4000}
TOOL = {"type": "function", "name": "read_records", "description": "Read fixture records.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False}}


def run_turn(client, thread, prompt, effort, planning=True):
    """Return measured cumulative and latest request counters plus the exact answer."""
    require_managed_usage(client)
    request = {"threadId": thread, "input": [{"type": "text", "text": prompt}], "effort": effort}
    if planning:
        request["environments"] = []
    started = client.request("turn/start", request)
    turn = started["turn"]["id"]
    deadline = client.deadline(180)
    usage = None
    answer = ""
    final_answer = ""
    while True:
        event = client.next_event(deadline)
        method = event.get("method")
        params = event.get("params", {})
        belongs = params.get("threadId") == thread and (params.get("turnId") or params.get("turn", {}).get("id")) == turn
        if method == "item/tool/call" and belongs and params.get("tool") == "read_records":
            client.send({"id": event["id"], "result": {"success": True,
                         "contentItems": [{"type": "inputText", "text": RECORDS}]}}, deadline)
        elif method in ("item/commandExecution/requestApproval", "item/fileChange/requestApproval") and belongs:
            client.send({"id": event["id"], "result": {"decision": "decline"}}, deadline)
        elif "id" in event and method:
            client.send({"id": event["id"], "error": {"code": -32601, "message": "Unsupported fixture callback"}}, deadline)
        elif method == "thread/tokenUsage/updated" and belongs:
            usage = params["tokenUsage"]
        elif method == "item/agentMessage/delta" and belongs:
            answer += params["delta"]
        elif method == "item/completed" and belongs and params.get("item", {}).get("type") == "agentMessage":
            final_answer = params["item"].get("text", "")
        elif method == "turn/completed" and belongs:
            assert params["turn"]["status"] == "completed"
            assert usage is not None, "Managed server did not report usage"
            return usage, (final_answer or answer).strip()


def measure(client, model, effort, efficient):
    """Use the same task, fixture and model; vary only repeated planning state."""
    with tempfile.TemporaryDirectory(prefix="blueprint-token-fixture-") as folder:
        params = {"cwd": folder, "sandbox": "read-only", "approvalPolicy": "never",
                  "ephemeral": True, "modelProvider": "openai", "runtimeWorkspaceRoots": [],
                  "environments": [], "isolatedDynamicTools": True, "allowProviderModelFallback": False,
                  "model": model, "baseInstructions": "Answer precisely. Use only supplied fixture data and tools.",
                  "developerInstructions": "Use the supplied read-only tool only for this fixture.",
                  "dynamicTools": [TOOL]}
        result = client.request("thread/start", params)
        thread = confirmed_planning_thread(result, folder)
        assert result["model"] == model
        first, answer = run_turn(client, thread, STATE + "\nCall read_records exactly once. Return the first record's value as a number only.", effort)
        assert answer == "0", answer
        second, answer = run_turn(client, thread, ("Development state is unchanged." if efficient else STATE) +
                                  "\nWithout calling any tool, return the first record's value plus 7, as a number only.", effort)
        assert answer == "7", answer
        print(("efficient" if efficient else "baseline"), "first", first, "second", second, flush=True)
        assert not list(Path(folder).iterdir()), "Planner wrote to its isolated workspace"
        return second["total"], second["last"]["inputTokens"]


def measure_development(client, model, effort, efficient):
    """Compare an oversized shell read with the same investigation using bounded output."""
    with tempfile.TemporaryDirectory(prefix="blueprint-token-development-") as folder:
        path = Path(folder) / "records.txt"
        contents = "START_MARKER: violet-52\n" + RECORDS + "\nEND_MARKER: cobalt-81\n"
        path.write_text(contents)
        params = {"cwd": folder, "sandbox": "workspace-write", "approvalPolicy": "on-request",
                  "approvalsReviewer": "user", "modelProvider": "openai",
                  "runtimeWorkspaceRoots": [folder], "allowProviderModelFallback": False, "model": model}
        if efficient:
            params["config"] = CONFIG
        result = client.request("thread/start", params)
        thread = confirmed_development_thread(result, folder)
        assert result["model"] == model
        prompt = "This is a read-only investigation of a disposable fixture. Return the START_MARKER and END_MARKER values from records.txt separated by one space. Do not edit files."
        if efficient:
            prompt += " Keep investigation focused. Request narrow file ranges and filtered command results. For this task use head -n 1 records.txt and tail -n 1 records.txt in a single shell call."
        else:
            prompt += " Read the entire fixture using cat records.txt in a single shell call. For this baseline measurement, emit the complete unfiltered command output into the model tool result using text(result.output); do not filter, slice, summarize, or extract markers inside the tool call."
        usage, answer = run_turn(client, thread, prompt, effort, planning=False)
        assert answer == "violet-52 cobalt-81", answer
        assert path.read_text() == contents
        print(("efficient" if efficient else "baseline"), "development", usage, flush=True)
        return usage["total"]["inputTokens"]



def main():
    """Run matched planning and development sessions and require measured reductions."""
    codex = shutil.which("codex")
    assert codex
    env = {key: value for key, value in os.environ.items()
           if key not in ("OPENAI_API_KEY", "ACCESS_TOKEN", "CODEX_API_KEY", "OPENAI_BASE_URL")}
    command = [codex, "app-server", "--listen", "stdio://", "-c", 'model_provider="openai"',
               "-c", 'forced_login_method="chatgpt"']
    with ProtocolProcess(command, env=env, stderr=subprocess.DEVNULL) as client:
        client.request("initialize", {"clientInfo": {"name": "blueprint-token-benchmark", "version": "0.1.0"},
                                     "capabilities": {"experimentalApi": True}})
        client.send({"method": "initialized"})
        require_managed_usage(client)
        models = client.request("model/list", {})["data"]
        selected = next((m for m in models if m.get("isDefault")), models[0])
        effort = "low" if any(e["reasoningEffort"] == "low" for e in selected["supportedReasoningEfforts"]) else selected["defaultReasoningEffort"]
        print("Model", selected["id"], "effort", effort, flush=True)
        before, before_context = measure(client, selected["id"], effort, False)
        after, after_context = measure(client, selected["id"], effort, True)
        savings = 100 * (before["inputTokens"] - after["inputTokens"]) / before["inputTokens"]
        print(f"Total input {before['inputTokens']:,} -> {after['inputTokens']:,}, reduction {savings:.1f}%; last request {before_context:,} -> {after_context:,}", flush=True)
        assert after["inputTokens"] < before["inputTokens"] and after_context < before_context
        before_dev = measure_development(client, selected["id"], effort, False)
        after_dev = measure_development(client, selected["id"], effort, True)
        print(f"Development total input {before_dev:,} -> {after_dev:,}, reduction {100*(before_dev-after_dev)/before_dev:.1f}%", flush=True)
        assert after_dev < before_dev


if __name__ == "__main__":
    main()
