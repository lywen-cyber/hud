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

from server import (Jobs, JobConflict, ProviderError, handler_for, muse_report,
                    openrouter_report, token_is_strong)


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
        payload = json.loads(sent.data)
        self.assertEqual(payload["model"], "deepseek/deepseek-chat")
        self.assertEqual(payload["max_output_tokens"], 1200)
        self.assertEqual(result["requestID"], data["requestID"])

    def test_provider_caps_and_normalization(self):
        data = request()
        output = {"status": "completed", "usage": {"input_tokens": 10, "cost": 0.001},
                  "output": [{"type": "message", "content": [
                      {"type": "output_text",
                       "text": json.dumps({"summary": " 汇报 ", "next": "  ", "obstacle": ""})}]}]}
        with patch.dict(os.environ, {"OPENROUTER_API_KEY": "test-only"}, clear=True):
            with patch("urllib.request.urlopen", return_value=io.BytesIO(json.dumps(output).encode())):
                result = openrouter_report(data)
        self.assertIsNone(result["next"])      # empty -> null
        self.assertIsNone(result["obstacle"])
        self.assertEqual(result["usage"]["input_tokens"], 10)
        # Oversized provider response is rejected as format, not parsed.
        with patch.dict(os.environ, {"OPENROUTER_API_KEY": "test-only"}, clear=True):
            with patch("urllib.request.urlopen", return_value=io.BytesIO(b"x" * 300000)):
                with self.assertRaises(ProviderError) as err:
                    openrouter_report(data)
        self.assertEqual(err.exception.category, "format")
        # HTTP 429 classifies as rate_limit with status, no body leaked.
        http_err = urllib.error.HTTPError("https://x", 429, "slow down", None, io.BytesIO(b"secret-body"))
        with patch.dict(os.environ, {"OPENROUTER_API_KEY": "test-only"}, clear=True):
            with patch("urllib.request.urlopen", side_effect=http_err):
                with self.assertRaises(ProviderError) as err:
                    openrouter_report(data)
        self.assertEqual((err.exception.category, err.exception.status), ("rate_limit", 429))

    def test_sync_preserves_schedule(self):
        data = request()
        job = self.jobs.create(data, 3600)
        self.jobs.run_one()
        done = self.jobs.get(job["id"])
        self.assertIsNotNone(done["result"]["completedAt"])
        self.assertTrue(done["result"]["runID"])
        self.assertFalse(done["resultStale"])
        data["next"] = "核对新材料"
        data["note"] = "新说明"
        updated = self.jobs.sync(job["id"], data, interval=7200)
        # Previous result kept, flagged as old snapshot; note+interval updated.
        self.assertIsNotNone(updated["result"])
        self.assertTrue(updated["resultStale"])
        self.assertEqual(updated["result"]["completedAt"], done["result"]["completedAt"])
        self.assertEqual(updated["intervalSeconds"], 7200)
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
            # Request/result files are cleaned up after success.
            self.assertEqual(list(folder.glob("*.request.json")), [])
            self.assertEqual(list(folder.glob("*.result.json")), [])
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
        self.assertEqual(self.jobs.get(job["id"])["errorCategory"], "unknown")
        restarted = Jobs(self.jobs.path, report)
        self.assertEqual(restarted.get(job["id"])["state"], "failed")


    def test_concurrent_create_same_request_id(self):
        data = request()
        results, errors = [], []
        def create():
            try:
                results.append(self.jobs.create(dict(data), 0)["id"])
            except Exception as exc:  # noqa: BLE001 - collected for assertion
                errors.append(exc)
        threads = [threading.Thread(target=create) for _ in range(12)]
        for t in threads: t.start()
        for t in threads: t.join()
        self.assertEqual(errors, [])
        self.assertEqual(set(results), {data["requestID"]})
        # Same ID, different payload: exactly the conflicts raise, no crash.
        changed = dict(data, title="别的标题")
        with self.assertRaises(JobConflict):
            self.jobs.create(changed, 0)

    def test_retry_and_delete(self):
        # Failed one-shot can be retried and then succeeds.
        self.jobs.provider = lambda _: (_ for _ in ()).throw(ProviderError("auth", 401))
        job = self.jobs.create(request(), 0)
        self.jobs.run_one()
        failed = self.jobs.get(job["id"])
        self.assertEqual(failed["errorCategory"], "auth")
        self.assertIn("鉴权", failed["error"])
        self.jobs.provider = report
        retried = self.jobs.retry(job["id"])
        self.assertEqual(retried["state"], "queued")
        self.assertTrue(retried["enabled"])
        with self.assertRaises(JobConflict):
            self.jobs.retry(job["id"])  # already queued
        self.jobs.run_one()
        self.assertEqual(self.jobs.get(job["id"])["state"], "completed")
        # Completed recurring: retry runs now; stopped: retry resumes.
        rec = self.jobs.create(request(), 3600)
        self.jobs.run_one()
        self.assertFalse(self.jobs.run_one())
        self.jobs.retry(rec["id"])
        self.assertTrue(self.jobs.run_one())
        self.jobs.stop(rec["id"])
        self.assertFalse(self.jobs.get(rec["id"])["enabled"])
        self.jobs.retry(rec["id"])
        self.assertTrue(self.jobs.get(rec["id"])["enabled"])
        self.jobs.run_one()
        # Real delete removes the row; stop alone does not.
        self.jobs.stop(rec["id"])
        self.assertIsNotNone(self.jobs.get(rec["id"]))
        self.assertTrue(self.jobs.delete(rec["id"]))
        self.assertIsNone(self.jobs.get(rec["id"]))
        self.assertFalse(self.jobs.delete(rec["id"]))
        self.assertIsNone(self.jobs.retry(rec["id"]))

    def test_failed_recurring_keeps_old_result(self):
        job = self.jobs.create(request(), 3600)
        self.jobs.run_one()
        first = self.jobs.get(job["id"])["result"]
        self.jobs.retry(job["id"])
        self.jobs.provider = lambda _: (_ for _ in ()).throw(ProviderError("timeout"))
        self.jobs.run_one()
        after = self.jobs.get(job["id"])
        self.assertEqual(after["state"], "failed")
        self.assertEqual(after["errorCategory"], "timeout")
        self.assertTrue(after["enabled"])  # schedule continues
        self.assertEqual(after["result"]["responseID"], first["responseID"])
        self.assertEqual(after["result"]["completedAt"], first["completedAt"])
        self.assertEqual(after["result"]["runID"], first["runID"])

    def test_bridge_timeout_cleans_files(self):
        folder = Path(self.temp.name)
        with patch.dict(os.environ, {"MUSE_BRIDGE_DIR": str(folder)}):
            with self.assertRaises(ProviderError) as err:
                muse_report(request(), timeout=0.3)
        self.assertEqual(err.exception.category, "bridge")
        self.assertEqual(list(folder.glob("*.request.json")), [])
        self.assertEqual(list(folder.glob("*.tmp")), [])

    def test_restart_at_least_once(self):
        job = self.jobs.create(request(), 3600)
        stopped = self.jobs.create(request(), 0)
        import sqlite3
        with sqlite3.connect(self.jobs.path) as db:
            db.execute("UPDATE jobs SET state='running' WHERE id=?", (job["id"],))
            db.execute("UPDATE jobs SET state='running', enabled=0 WHERE id=?", (stopped["id"],))
        restarted = Jobs(self.jobs.path, report)
        self.assertEqual(restarted.get(job["id"])["state"], "queued")
        self.assertEqual(restarted.get(stopped["id"])["state"], "stopped")

    def test_token_entropy(self):
        self.assertFalse(token_is_strong("a" * 64))
        self.assertFalse(token_is_strong("passwordpasswordpasswordpassword"))
        self.assertFalse(token_is_strong("short"))
        import secrets
        self.assertTrue(token_is_strong(secrets.token_urlsafe(32)))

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
            # Retry endpoint requeues; purge really deletes.
            req = urllib.request.Request(base + "/v1/jobs/" + job["id"] + "/retry", b"",
                                         {"Authorization": "Bearer " + token}, method="POST")
            with urllib.request.urlopen(req) as response:
                self.assertEqual(json.load(response)["state"], "queued")
            req = urllib.request.Request(base + "/v1/jobs/" + job["id"] + "/retry", b"",
                                         {"Authorization": "Bearer " + token}, method="POST")
            with self.assertRaises(urllib.error.HTTPError) as error:
                urllib.request.urlopen(req)
            self.assertEqual(error.exception.code, 409)
            error.exception.close()
            req = urllib.request.Request(base + "/v1/jobs/" + job["id"] + "?purge=1",
                                         headers={"Authorization": "Bearer " + token}, method="DELETE")
            with urllib.request.urlopen(req) as response:
                self.assertTrue(json.load(response)["deleted"])
            req = urllib.request.Request(base + "/v1/jobs/" + job["id"],
                                         headers={"Authorization": "Bearer " + token})
            with self.assertRaises(urllib.error.HTTPError) as error:
                urllib.request.urlopen(req)
            self.assertEqual(error.exception.code, 404)
            error.exception.close()
        finally:
            server.shutdown()
            server.server_close()
            thread.join()


class DatabaseErrorMappingTests(unittest.TestCase):
    def test_db_error_maps_to_503_json(self):
        import sqlite3
        class Broken:
            def create(self, *_):
                raise sqlite3.OperationalError("database is locked")
        token = "test-token-" * 4
        server = ThreadingHTTPServer(("127.0.0.1", 0), handler_for(Broken(), token))
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            data = json.dumps({"request": request(), "intervalSeconds": 0}).encode()
            req = urllib.request.Request(
                "http://127.0.0.1:" + str(server.server_port) + "/v1/jobs", data,
                {"Authorization": "Bearer " + token, "Content-Type": "application/json"})
            with self.assertRaises(urllib.error.HTTPError) as error:
                urllib.request.urlopen(req)
            self.assertEqual(error.exception.code, 503)
            self.assertEqual(json.load(error.exception), {"error": "database unavailable"})
            error.exception.close()
        finally:
            server.shutdown(); server.server_close(); thread.join()


if __name__ == "__main__":
    unittest.main()
