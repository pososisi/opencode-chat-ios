#!/usr/bin/env python3
"""Optional real-engine smoke test, no installs or API credentials.

Run: python3 Gateway/opencode-runtime.test.py /path/to/opencode
Alternatively set OPENCODE_BIN. Tested on OpenCode 2.5.0.

Only the local fixture supplies responses. OpenCode's model downloads and
updater are disabled, and a local deny proxy rejects non-loopback traffic
from clients that use HTTP_PROXY/HTTPS_PROXY. Run a trusted CLI binary.
"""
import argparse
import http.server
import json
import os
import pathlib
import shutil
import signal
import subprocess
import tempfile
import threading

TOKEN = "opened-fixture-only"
MODEL = "fixture-model"


def chat_events():
    def chunk(delta, finish):
        return {
            "id": "chatcmpl-fixture", "object": "chat.completion.chunk",
            "created": 1760000000, "model": MODEL,
            "choices": [{"index": 0, "delta": delta, "finish_reason": finish}],
        }
    events = [chunk({"role": "assistant", "content": "OK"}, None), chunk({}, "stop")]
    return "".join("data: " + json.dumps(event) + "\n\n" for event in events) + "data: [DONE]\n\n"


def responses_events():
    response = {
        "id": "resp_fixture", "object": "response", "created_at": 1760000000,
        "model": MODEL, "status": "in_progress", "output": [],
    }
    message = {
        "id": "msg_fixture", "type": "message", "role": "assistant",
        "status": "in_progress", "content": [],
    }
    part = {"type": "output_text", "text": "", "annotations": [], "logprobs": []}
    item = {"item_id": "msg_fixture", "output_index": 0, "content_index": 0}
    final_part = {**part, "text": "OK"}
    final_message = {**message, "status": "completed", "content": [final_part]}
    events = [
        {"type": "response.created", "response": response},
        {"type": "response.output_item.added", "output_index": 0, "item": message},
        {"type": "response.content_part.added", **item, "part": part},
        {"type": "response.output_text.delta", **item, "delta": "OK", "logprobs": []},
        {"type": "response.output_text.done", **item, "text": "OK", "logprobs": []},
        {"type": "response.content_part.done", **item, "part": final_part},
        {"type": "response.output_item.done", "output_index": 0, "item": final_message},
        {"type": "response.completed", "response": {
            **response, "status": "completed", "output": [final_message],
            "usage": {
                "input_tokens": 5, "output_tokens": 1, "total_tokens": 6,
                "input_tokens_details": {"cached_tokens": 0},
                "output_tokens_details": {"reasoning_tokens": 0},
            },
        }},
    ]
    return "".join(
        "event: " + event["type"] + "\ndata: "
        + json.dumps({**event, "sequence_number": i}) + "\n\n"
        for i, event in enumerate(events)
    )


class Fixture(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_CONNECT(self):
        self.send_error(403, "The fixture does not forward traffic")

    def do_GET(self):
        self.send_error(404, "No real model or remote catalog is served")

    def do_POST(self):
        if self.path not in ("/v1/chat/completions", "/v1/responses"):
            self.send_error(404)
            return
        try:
            size = int(self.headers.get("Content-Length", "0"))
            assert 0 < size < 4_000_000
            body = json.loads(self.rfile.read(size))
        except (ValueError, AssertionError):
            self.send_error(400)
            return
        valid_key = self.headers.get("Authorization") == "Bearer " + TOKEN
        self.server.records.append((self.path, valid_key, body.get("model"), body.get("stream")))
        if not valid_key:
            self.send_error(401)
            return
        text = chat_events() if self.path == "/v1/chat/completions" else responses_events()
        data = text.encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def clean_env(folder, origin):
    # An owner’s actual API keys, cloud identity, proxy credentials and config
    # paths never reach this process. Test-only directories and key are distinct.
    env = {name: os.environ[name] for name in (
        "PATH", "LANG", "LC_ALL", "LC_CTYPE", "SSL_CERT_FILE", "SSL_CERT_DIR",
    ) if name in os.environ}
    for directory, variable in (
        ("home", "HOME"), ("config", "XDG_CONFIG_HOME"), ("data", "XDG_DATA_HOME"),
        ("state", "XDG_STATE_HOME"), ("cache", "XDG_CACHE_HOME"),
    ):
        location = folder / directory
        location.mkdir()
        env[variable] = str(location)
    env.update({
        "HTTP_PROXY": origin, "HTTPS_PROXY": origin, "ALL_PROXY": origin,
        "http_proxy": origin, "https_proxy": origin, "all_proxy": origin,
        "NO_PROXY": "127.0.0.1,localhost", "no_proxy": "127.0.0.1,localhost",
        "OPENCODE_DISABLE_AUTOUPDATE": "true", "OPENCODE_DISABLE_MODELS_FETCH": "true",
        "OPENCODE_DISABLE_FREE_MODELS": "true", "OPENCODE_MODELS_URL": origin + "/models.json",
    })
    return env


def run_cli(binary, work, env):
    proc = subprocess.Popen(
        [binary, "run", "--standalone", "--model", "fixture/" + MODEL, "Reply OK"],
        cwd=work, env=env, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
        start_new_session=True,
    )
    try:
        stdout, stderr = proc.communicate(timeout=45)
    except BaseException as error:
        if proc.poll() is None:
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
        proc.communicate()
        if isinstance(error, subprocess.TimeoutExpired):
            raise AssertionError("OpenCode did not complete within 45 seconds") from None
        raise
    assert proc.returncode == 0, f"CLI exit code {proc.returncode}: {stderr[-800:]}"
    assert stdout.strip() == "OK", f"Expected OK, got {stdout[-500:]!r}"


def verify(binary, root, server, package, path, label):
    folder = root / label
    folder.mkdir()
    work = folder / "work"
    work.mkdir()
    origin = "http://127.0.0.1:" + str(server.server_port)
    config = {
        "providers": {
            "fixture": {
                "name": "Fixture provider",
                "package": package,
                "settings": {"baseURL": origin + "/v1", "apiKey": TOKEN},
                "models": {MODEL: {"name": "Fixture model"}},
            }
        }
    }
    (work / "opencode.json").write_text(json.dumps(config))
    first = len(server.records)
    run_cli(binary, work, clean_env(folder, origin))
    actual = server.records[first:]
    assert actual, f"{label}: no fixture requests"
    assert all(record == (path, True, MODEL, True) for record in actual), (
        f"{label}: wrong endpoint, auth, model or streaming flag: {actual}"
    )
    print(f"{label}: OK; {len(actual)} authenticated streaming request(s) to {path}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("opencode", nargs="?", default=os.environ.get("OPENCODE_BIN"))
    args = parser.parse_args()
    if not args.opencode:
        parser.error("pass an executable path or set OPENCODE_BIN")
    binary = shutil.which(args.opencode)
    if not binary:
        parser.error("OpenCode executable not found")
    binary = str(pathlib.Path(binary).absolute())

    with tempfile.TemporaryDirectory(prefix="opened-opencode-fixture-") as temp:
        root = pathlib.Path(temp)
        with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
            server.records = []
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                verify(binary, root, server, "@opencode/ai/providers/openai-compatible",
                       "/v1/chat/completions", "native-chat")
                verify(binary, root, server, "@opencode/ai/providers/openai-compatible/responses",
                       "/v1/responses", "native-responses")
                verify(binary, root, server, "aisdk:@ai-sdk/openai-compatible",
                       "/v1/chat/completions", "legacy-chat")
            finally:
                server.shutdown()
                thread.join()


if __name__ == "__main__":
    main()
