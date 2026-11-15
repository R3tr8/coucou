#!/usr/bin/env python3
"""Black-box tests of the nb-hook.py client embedded in HookServer.swift.

The relay is extracted from the Swift source (GitHub variant), run against a fake
Coucou server on a Unix socket in a throw-away HOME, and its stdout is checked.
Covers the request-id handshake: a response with a missing or different request_id
must leave the hook silent (= "ask"), and a response meant for a displaced request
must never be accepted by the request that replaced it.
"""
import json
import os
import re
import socket
import subprocess
import sys
import tempfile
import threading

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SWIFT = os.path.join(ROOT, "NotchBuddy", "Sources", "App", "HookServer.swift")

APPROVAL = {
    "hook_event_name": "PermissionRequest",
    "tool_name": "Bash",
    "tool_input": {"command": "ls"},
    "session_id": "s1",
    "cwd": "/tmp",
}
QUESTIONS = [{"question": "Pick?", "header": "H", "multiSelect": False,
              "options": [{"label": "A", "description": ""}, {"label": "B", "description": ""}]}]
ASK = {"tool_name": "AskUserQuestion", "tool_input": {"questions": QUESTIONS},
       "session_id": "s1", "cwd": "/tmp"}


def extract_hook(src):
    """Returns the GitHub nb-hook.py source, with Swift string escapes undone."""
    m = re.search(r'private let nbHookPythonGitHub = """\n(.*?)\n"""', src, re.S)
    assert m, "nbHookPythonGitHub not found"
    return m.group(1).replace("\\\\", "\\")


class FakeApp:
    """Accepts hook connections, records their payloads, answers on demand."""

    def __init__(self, sock_path):
        os.makedirs(os.path.dirname(sock_path), exist_ok=True)
        self.srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.srv.bind(sock_path)
        self.srv.listen(8)
        self.conns = []          # (payload, connection)
        self.cv = threading.Condition()
        threading.Thread(target=self._accept, daemon=True).start()

    def _accept(self):
        while True:
            try:
                c, _ = self.srv.accept()
            except OSError:
                return
            buf = b""
            while b"\n" not in buf:
                chunk = c.recv(4096)
                if not chunk:
                    break
                buf += chunk
            with self.cv:
                self.conns.append((json.loads(buf), c))
                self.cv.notify_all()

    def wait_for(self, n):
        with self.cv:
            assert self.cv.wait_for(lambda: len(self.conns) >= n, timeout=10), "hook never connected"
            return self.conns[n - 1]

    @staticmethod
    def reply(conn, obj):
        conn.sendall((json.dumps(obj) + "\n").encode())
        conn.close()


def start_hook(script, home, payload, *args):
    return subprocess.Popen(["python3", script, *args], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, env={**os.environ, "HOME": home}), json.dumps(payload).encode()


def finish(proc_and_input):
    proc, data = proc_and_input
    out, _ = proc.communicate(data, timeout=15)
    return out.decode().strip()


def run_with_reply(script, home, app, payload, make_reply, *args, nth):
    p = start_hook(script, home, payload, *args)
    # feed stdin without waiting so the hook can connect
    p[0].stdin.write(p[1]); p[0].stdin.close()
    got, conn = app.wait_for(nth)
    reply = make_reply(got)
    if reply is not None:
        app.reply(conn, reply)
    else:
        conn.close()
    out = p[0].stdout.read().decode().strip()
    p[0].wait(timeout=15)
    return got, out


def main():
    src = open(SWIFT, encoding="utf-8").read()
    hook_src = extract_hook(src)
    # Both embedded copies must agree on the request-id logic.
    assert src.count("request_id = str(uuid.uuid4())") == 4, "expected 2 uuid sites in each of the 2 copies"
    checks = 0

    # /tmp keeps the socket path under the 104-byte sun_path limit
    with tempfile.TemporaryDirectory(prefix="cc.", dir="/tmp") as home:
        script = os.path.join(home, "nb-hook.py")
        with open(script, "w") as f:
            f.write(hook_src)
        sock = os.path.join(home, "Library", "Application Support", "NotchBuddy", "nb.sock")
        app = FakeApp(sock)
        n = 0

        def is_allow(out):
            return bool(out) and json.loads(out)["hookSpecificOutput"]["decision"]["behavior"] == "allow"

        # 1. approval: matching request_id → allow
        n += 1
        got, out = run_with_reply(script, home, app, APPROVAL,
                                  lambda p: {"permissionDecision": "allow", "request_id": p["coucou_request_id"]}, nth=n)
        assert re.fullmatch(r"[0-9a-f-]{36}", got["coucou_request_id"]), got
        assert is_allow(out), out; checks += 2

        # 2. approval: response without request_id → silent (ask)
        n += 1
        _, out = run_with_reply(script, home, app, APPROVAL, lambda p: {"permissionDecision": "allow"}, nth=n)
        assert out == "", out; checks += 1

        # 3. approval: response with a different request_id → silent (ask)
        n += 1
        _, out = run_with_reply(script, home, app, APPROVAL,
                                lambda p: {"permissionDecision": "allow", "request_id": "other"}, nth=n)
        assert out == "", out; checks += 1

        # 4. approval: "ask" with the right id → silent
        n += 1
        _, out = run_with_reply(script, home, app, APPROVAL,
                                lambda p: {"permissionDecision": "ask", "request_id": p["coucou_request_id"]}, nth=n)
        assert out == "", out; checks += 1

        # 5. --ask: matching id → answers forwarded; mismatched id → silent
        n += 1
        _, out = run_with_reply(script, home, app, ASK,
                                lambda p: {"permissionDecision": "answer", "request_id": p["coucou_request_id"],
                                           "answers": {"Pick?": "A"}}, "--ask", nth=n)
        assert json.loads(out)["hookSpecificOutput"]["updatedInput"]["answers"] == {"Pick?": "A"}, out; checks += 1
        n += 1
        got, out = run_with_reply(script, home, app, ASK,
                                  lambda p: {"permissionDecision": "answer", "request_id": "stale",
                                             "answers": {"Pick?": "A"}}, "--ask", nth=n)
        assert got["coucou_kind"] == "ask_user_question" and got["coucou_request_id"]
        assert out == "", out; checks += 2

        # 6. concurrent requests: B displaces A.
        #    A must get "ask"; a decision carrying A's id must not be accepted by B.
        n += 1
        a = start_hook(script, home, APPROVAL)
        a[0].stdin.write(a[1]); a[0].stdin.close()
        a_payload, a_conn = app.wait_for(n)
        n += 1
        b = start_hook(script, home, APPROVAL)
        b[0].stdin.write(b[1]); b[0].stdin.close()
        b_payload, b_conn = app.wait_for(n)
        a_id, b_id = a_payload["coucou_request_id"], b_payload["coucou_request_id"]
        assert a_id != b_id; checks += 1

        # app displaces A: "ask" on A's connection
        app.reply(a_conn, {"permissionDecision": "ask", "request_id": a_id})
        assert a[0].stdout.read().decode().strip() == "", "displaced request A must get ask"; checks += 1
        a[0].wait(timeout=15)

        # a late click on A's card (A's id) reaches B's connection: B must reject it
        app.reply(b_conn, {"permissionDecision": "allow", "request_id": a_id})
        assert b[0].stdout.read().decode().strip() == "", "B accepted a response carrying A's id"; checks += 1
        b[0].wait(timeout=15)

        # and B still accepts its own id (fresh pair, same shape)
        n += 1
        got, out = run_with_reply(script, home, app, APPROVAL,
                                  lambda p: {"permissionDecision": "allow", "request_id": p["coucou_request_id"]}, nth=n)
        assert is_allow(out); checks += 1

        # 7. app unreachable → silent, exit 0
        app.srv.close()
        os.remove(sock)
        proc = subprocess.run(["python3", script], input=json.dumps(APPROVAL).encode(),
                              capture_output=True, env={**os.environ, "HOME": home}, timeout=15)
        assert proc.returncode == 0 and proc.stdout == b""; checks += 1

    print(f"Hook client: {checks} checks passed")


if __name__ == "__main__":
    sys.exit(main())
