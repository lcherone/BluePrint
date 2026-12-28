"""Bounded client for disposable App Server and helper integration checks."""
from collections import deque
import json
import os
from pathlib import Path
import select
import signal
import subprocess
import time

# These verification scripts rely on Python assertions for their checks.
# Fail before any transport starts rather than silently omit validation.
if not __debug__:
    raise RuntimeError("Verification requires assertions; run Python without -O or PYTHONOPTIMIZE.")

MAX_FRAME = 256 * 1024 * 1024


class ProtocolProcess:
    """Own a line-delimited JSON process, preserving events across requests."""

    def __init__(self, command, *, env=None, timeout=45, stderr=None):
        self.process = subprocess.Popen(
            command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            env=env, bufsize=0, start_new_session=True, stderr=stderr,
        )
        os.set_blocking(self.process.stdin.fileno(), False)
        os.set_blocking(self.process.stdout.fileno(), False)
        self.timeout = timeout
        self.counter = 0
        self.notifications = deque()
        self._buffer = bytearray()
        self._scanned = 0

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc, traceback):
        try:
            self.close()
        except Exception as error:
            if exc is None:
                raise
            if hasattr(exc, "add_note"):
                exc.add_note(f"Process cleanup also failed: {error}")

    def deadline(self, timeout=None):
        """Return a monotonic deadline for a request or complete test turn."""
        return time.monotonic() + (self.timeout if timeout is None else timeout)

    @staticmethod
    def _remaining(deadline):
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise TimeoutError("Protocol operation timed out")
        return remaining

    def send(self, message, deadline=None):
        """Send an entire frame with a deadline even if the child stops reading."""
        deadline = self.deadline() if deadline is None else deadline
        frame = memoryview(json.dumps(message, separators=(",", ":")).encode() + b"\n")
        if len(frame) > MAX_FRAME:
            raise ValueError("Protocol frame exceeds the size limit")
        fd = self.process.stdin.fileno()
        while frame:
            if not select.select([], [fd], [], self._remaining(deadline))[1]:
                raise TimeoutError("Protocol process stopped reading")
            try:
                count = os.write(fd, frame[:65536])
            except BlockingIOError:
                continue
            if count <= 0:
                raise RuntimeError("Protocol process stopped accepting input")
            frame = frame[count:]

    def receive(self, deadline=None):
        """Read the next wire frame, failing promptly on EOF or stalled input."""
        deadline = self.deadline() if deadline is None else deadline
        fd = self.process.stdout.fileno()
        while True:
            self._remaining(deadline)
            end = self._buffer.find(b"\n", self._scanned)
            if end >= 0:
                if end + 1 > MAX_FRAME:
                    raise ValueError("Protocol frame exceeds the size limit")
                frame = self._buffer[:end]
                del self._buffer[:end + 1]
                self._scanned = 0
                message = json.loads(frame)
                if not isinstance(message, dict):
                    raise ValueError("Expected a protocol object")
                if message.get("localEvent") == "serverExited":
                    raise RuntimeError(message.get("reason") or "Protocol server exited")
                return message
            if len(self._buffer) >= MAX_FRAME:
                raise ValueError("Protocol frame exceeds the size limit")
            self._scanned = len(self._buffer)
            if not select.select([fd], [], [], self._remaining(deadline))[0]:
                raise TimeoutError("Protocol process stopped responding")
            try:
                chunk = os.read(fd, 65536)
            except BlockingIOError:
                continue
            if not chunk:
                raise RuntimeError("Protocol process exited or returned a truncated frame")
            self._buffer.extend(chunk)

    def request(self, method, params, *, local=False):
        """Await the matching reply without discarding intervening events."""
        self.counter += 1
        request_id = self.counter
        key = "localId" if local else "id"
        message = (
            {**params, key: request_id, "local": method}
            if local
            else {key: request_id, "method": method, "params": params}
        )
        deadline = self.deadline()
        self.send(message, deadline)
        while True:
            event = self.receive(deadline)
            if event.get(key) == request_id and "method" not in event:
                if "error" in event:
                    error = event["error"]
                    detail = error.get("message", "Protocol request failed") if isinstance(error, dict) else str(error)
                    raise RuntimeError(detail)
                return event["result"]
            self.notifications.append(event)

    def next_event(self, deadline=None):
        """Deliver queued notifications in their original order before reading."""
        if deadline is not None:
            self._remaining(deadline)
        if self.notifications:
            return self.notifications.popleft()
        return self.receive(deadline)

    def close(self):
        """Close the owned input and reap the process, even after a timeout."""
        if not self.process.stdin.closed:
            self.process.stdin.close()
        try:
            status = self.process.wait(timeout=10)
            if status:
                raise RuntimeError(f"Owned protocol process exited with status {status}")
        except subprocess.TimeoutExpired as error:
            try:
                os.killpg(self.process.pid, signal.SIGTERM)
                self.process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                os.killpg(self.process.pid, signal.SIGKILL)
                self.process.wait(timeout=3)
            except ProcessLookupError:
                self.process.wait(timeout=3)
            raise TimeoutError("Owned protocol process did not shut down after input closed") from error
        finally:
            self.process.stdout.close()


def included_usage_allowed(response):
    """Match the application's included-allowance and spend-control checks."""
    if not isinstance(response, dict) or response.get("ordinaryUsageAllowed") is not True:
        return False
    by_id = response.get("rateLimitsByLimitId")
    if by_id is not None and not isinstance(by_id, dict):
        return False
    codex = by_id.get("codex") if by_id is not None else None
    if codex is None:
        codex = response.get("rateLimits")
        if codex is None:
            codex = {}
    if not isinstance(codex, dict):
        return False
    spend_control = codex.get("spendControlReached")
    if spend_control is not None and spend_control is not False:
        return False
    for key in ("primary", "secondary"):
        window = codex.get(key)
        if window is None:
            continue
        if not isinstance(window, dict):
            return False
        used = window.get("usedPercent")
        if type(used) not in (int, float) or not 0 <= used < 100 or int(used) != used:
            return False
    return True


def require_managed_usage(client):
    """Confirm managed ChatGPT identity and included usage before inference."""
    account = client.request("account/read", {"refreshToken": True}).get("account")
    if not isinstance(account, dict) or account.get("type") != "chatgpt":
        raise RuntimeError("Managed ChatGPT identity was not confirmed")
    if not included_usage_allowed(client.request("account/rateLimits/read", {})):
        raise RuntimeError("Included ChatGPT usage is exhausted or unavailable")
    return account


def _canonical_directory(value):
    path = Path(value)
    if not path.is_absolute():
        raise ValueError("Session path was not absolute")
    return path.resolve()


def _confirmed_thread(response, folder, ephemeral):
    """Confirm provider, canonical working directory and thread lifetime."""
    root = _canonical_directory(folder)
    thread = response["thread"]
    if not (
        response["modelProvider"] == "openai"
        and thread["modelProvider"] == "openai"
        and _canonical_directory(response["cwd"]) == root
        and _canonical_directory(thread["cwd"]) == root
        and thread["ephemeral"] is ephemeral
        and isinstance(thread["id"], str)
        and thread["id"]
    ):
        raise ValueError("Unexpected provider, location or thread type")
    return root, thread


def confirmed_planning_thread(response, folder):
    """Reject a planner unless its returned dynamic-only isolation is complete."""
    try:
        _, thread = _confirmed_thread(response, folder, ephemeral=True)
        sandbox = response["sandbox"]
        if not (
            response["isolatedDynamicTools"] is True
            and response["approvalPolicy"] == "never"
            and sandbox["type"] == "readOnly"
            and sandbox["networkAccess"] is False
            and response["runtimeWorkspaceRoots"] == []
            and thread["environments"] == []
        ):
            raise ValueError("Unexpected planner isolation")
        return thread["id"]
    except (KeyError, TypeError, ValueError, OSError, RuntimeError) as error:
        raise RuntimeError("App Server did not confirm isolated read-only planning") from error


def confirmed_development_thread(response, folder, approval_policy="on-request"):
    """Confirm the selected writable scope and user-reviewed approval policy."""
    try:
        root, thread = _confirmed_thread(response, folder, ephemeral=False)
        sandbox = response["sandbox"]
        writable = sandbox["writableRoots"]
        runtime = response["runtimeWorkspaceRoots"]
        if not (
            sandbox["type"] == "workspaceWrite"
            and sandbox["networkAccess"] is False
            and isinstance(runtime, list)
            and [_canonical_directory(value) for value in runtime] == [root]
            and isinstance(writable, list)
            and all(
                path == root or root in path.parents
                for path in map(_canonical_directory, writable)
            )
            and response["approvalPolicy"] == approval_policy
            and response["approvalsReviewer"] == "user"
        ):
            raise ValueError("Unexpected development permission scope")
        return thread["id"]
    except (KeyError, TypeError, ValueError, OSError, RuntimeError) as error:
        raise RuntimeError("App Server did not confirm restricted development scope") from error
