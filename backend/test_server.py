import json
import io
import os
import time
from unittest.mock import patch
import tempfile
import threading
import unittest
import urllib.error
import urllib.request
import uuid
from http.server import ThreadingHTTPServer
from pathlib import Path

from server import Jobs, handler_for, muse_report, openrouter_report


def request():
    return {"requestID": str(uuid.uuid4()), "missionID": str(uuid.uuid4()),
            "title": "上架应用", "next": "核对验收", "acceptance": "通过审核",
            "obstacle": "", "note": "检查卡点", "sources": []}


def report(data):
    return {"requestID": data["requestID"], "responseID": str(uuid.uuid4()),
            "summary": "先确认规则", "next": "联系验收方", "obstacle": None, "sources": []}


class ServiceTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.jobs = Jobs(Path(self.temp.name) / "jobs.sqlite3", report)

    def tearDown(self):
        self.temp.cleanup()

    def test_lifecycle_and_idempotency(self):
        data = request()
        job = self.jobs.create(data, 3600)
        self.assertEqual(job["state"], "queued")
        self.assertEqual(self.jobs.create(data, 3600)["id"], job["id"])
        self.assertTrue(self.jobs.run_one())
        result = self.jobs.get(job["id"])
        self.assertEqual(result["result"]["requestID"], data["requestID"])
        self.assertTrue(result["enabled"])
        self.assertFalse(self.jobs.run_one())
        self.assertFalse(self.jobs.stop(job["id"])["enabled"])
        self.assertFalse(self.jobs.run_one())

    def test_openrouter_request(self):
        data = request()
        output = {"status": "completed", "output": [{"type": "message", "content": [
            {"type": "output_text", "text": json.dumps({"summary": "汇报", "next": None, "obstacle": None})}]}]}
        with patch.dict(os.environ, {"OPENROUTER_API_KEY": "test-only"}, clear=True):
            with patch("urllib.request.urlopen", return_value=io.BytesIO(json.dumps(output).encode())) as call:
                result = openrouter_report(data)
        sent = call.call_args.args[0]
        self.assertEqual(sent.full_url, "https://openrouter.ai/api/v1/responses")
        self.assertEqual(json.loads(sent.data)["model"], "openai/gpt-4o-mini")
        self.assertEqual(result["requestID"], data["requestID"])

    def test_sync_preserves_schedule(self):
        data = request()
        job = self.jobs.create(data, 3600)
        self.jobs.run_one()
        data["next"] = "核对新材料"
        updated = self.jobs.sync(job["id"], data)
        self.assertIsNone(updated["result"])
        self.assertTrue(updated["enabled"])
        self.assertFalse(self.jobs.run_one())
        self.jobs.stop(job["id"])
        with self.assertRaises(ValueError):
            self.jobs.sync(job["id"], data)

    def test_muse_bridge(self):
        data = request()
        folder = Path(self.temp.name)
        def runner():
            for _ in range(100):
                files = list(folder.glob("*.request.json"))
                if files:
                    incoming = json.loads(files[0].read_text())
                    result = {**report(incoming), "runID": incoming["runID"]}
                    files[0].with_name(files[0].name.replace(".request.json", ".result.json")).write_text(json.dumps(result))
                    return
                time.sleep(0.02)
        thread = threading.Thread(target=runner)
        thread.start()
        try:
            with patch.dict(os.environ, {"MUSE_BRIDGE_DIR": str(folder)}):
                result = muse_report(data)
            self.assertEqual(result["requestID"], data["requestID"])
        finally:
            thread.join()

    def test_one_shot_and_validation(self):
        with self.assertRaises(ValueError):
            self.jobs.create(request(), 5)
        job = self.jobs.create(request(), 0)
        self.jobs.run_one()
        self.assertFalse(self.jobs.get(job["id"])["enabled"])

    def test_failure_and_restart(self):
        def fail(_):
            raise RuntimeError("private")
        self.jobs.provider = fail
        job = self.jobs.create(request(), 0)
        self.jobs.run_one()
        self.assertEqual(self.jobs.get(job["id"])["state"], "failed")
        self.assertNotIn("private", self.jobs.get(job["id"])["error"])
        restarted = Jobs(self.jobs.path, report)
        self.assertEqual(restarted.get(job["id"])["state"], "failed")

    def test_http_auth_and_jobs(self):
        token = "test-token-" * 4
        server = ThreadingHTTPServer(("127.0.0.1", 0), handler_for(self.jobs, token))
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        base = "http://127.0.0.1:" + str(server.server_port)
        try:
            with self.assertRaises(urllib.error.HTTPError) as error:
                urllib.request.urlopen(base + "/v1/jobs")
            self.assertEqual(error.exception.code, 401)
            error.exception.close()
            with self.assertRaises(urllib.error.HTTPError) as error:
                urllib.request.urlopen(base + "/v1/health")
            self.assertEqual(error.exception.code, 401)
            error.exception.close()
            req = urllib.request.Request(base + "/v1/health",
                                         headers={"Authorization": "Bearer " + token})
            with urllib.request.urlopen(req) as response:
                self.assertEqual(json.load(response), {"ok": True})
            data = json.dumps({"request": request(), "intervalSeconds": 0}).encode()
            req = urllib.request.Request(base + "/v1/jobs", data,
                                         {"Authorization": "Bearer " + token, "Content-Type": "application/json"})
            with urllib.request.urlopen(req) as response:
                job = json.load(response)
            self.jobs.run_one()
            req = urllib.request.Request(base + "/v1/jobs/" + job["id"],
                                         headers={"Authorization": "Bearer " + token})
            with urllib.request.urlopen(req) as response:
                self.assertEqual(json.load(response)["state"], "completed")
        finally:
            server.shutdown()
            server.server_close()
            thread.join()


if __name__ == "__main__":
    unittest.main()
