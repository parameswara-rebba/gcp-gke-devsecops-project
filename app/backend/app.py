"""Tasky API: a tiny to-do service used to practice DevOps tooling."""
import os
import json
import time
import uuid

from flask import Flask, jsonify, request, Response
from prometheus_client import Counter, Histogram, generate_latest, CONTENT_TYPE_LATEST

APP_VERSION = os.getenv("APP_VERSION", "dev")
APP_ENV = os.getenv("APP_ENV", "local")

REQUESTS = Counter("tasky_http_requests_total", "HTTP requests", ["method", "endpoint", "status"])
LATENCY = Histogram("tasky_http_request_seconds", "Request latency", ["endpoint"])
TASKS_CREATED = Counter("tasky_tasks_created_total", "Tasks created")


class MemoryStore:
    def __init__(self):
        self.items = {}

    def all(self):
        return list(self.items.values())

    def add(self, task):
        self.items[task["id"]] = task

    def delete(self, task_id):
        return self.items.pop(task_id, None) is not None

    def ping(self):
        return True


class RedisStore:
    KEY = "tasky:tasks"

    def __init__(self, host, port):
        import redis
        self.r = redis.Redis(host=host, port=port, decode_responses=True, socket_timeout=2)

    def all(self):
        return [json.loads(v) for v in self.r.hvals(self.KEY)]

    def add(self, task):
        self.r.hset(self.KEY, task["id"], json.dumps(task))

    def delete(self, task_id):
        return self.r.hdel(self.KEY, task_id) == 1

    def ping(self):
        try:
            return self.r.ping()
        except Exception:
            return False


def make_store():
    host = os.getenv("REDIS_HOST")
    if host:
        return RedisStore(host, int(os.getenv("REDIS_PORT", "6379")))
    return MemoryStore()


def create_app(store=None):
    app = Flask(__name__)
    app.store = store or make_store()

    @app.before_request
    def _start():
        request._t0 = time.time()

    @app.after_request
    def _metrics(resp):
        endpoint = request.url_rule.rule if request.url_rule else "unknown"
        if endpoint != "/metrics":
            REQUESTS.labels(request.method, endpoint, resp.status_code).inc()
            LATENCY.labels(endpoint).observe(time.time() - getattr(request, "_t0", time.time()))
        resp.headers["Access-Control-Allow-Origin"] = "*"
        resp.headers["Access-Control-Allow-Headers"] = "Content-Type"
        resp.headers["Access-Control-Allow-Methods"] = "GET,POST,DELETE,OPTIONS"
        return resp

    @app.get("/healthz")
    def healthz():
        return jsonify(status="ok")

    @app.get("/readyz")
    def readyz():
        ok = app.store.ping()
        return jsonify(ready=bool(ok)), (200 if ok else 503)

    @app.get("/api/version")
    def version():
        return jsonify(version=APP_VERSION, environment=APP_ENV)

    @app.get("/api/tasks")
    def list_tasks():
        return jsonify(sorted(app.store.all(), key=lambda t: t["created"]))

    @app.post("/api/tasks")
    def add_task():
        data = request.get_json(silent=True) or {}
        title = str(data.get("title", "")).strip()
        if not title:
            return jsonify(error="title is required"), 400
        task = {"id": uuid.uuid4().hex[:8], "title": title[:200], "created": time.time()}
        app.store.add(task)
        TASKS_CREATED.inc()
        return jsonify(task), 201

    @app.delete("/api/tasks/<task_id>")
    def delete_task(task_id):
        if app.store.delete(task_id):
            return "", 204
        return jsonify(error="not found"), 404

    @app.get("/metrics")
    def metrics():
        return Response(generate_latest(), mimetype=CONTENT_TYPE_LATEST)

    return app


app = create_app()

if __name__ == "__main__":
    # Dev server only; containers run gunicorn (see Dockerfile).
    app.run(host=os.getenv("HOST", "127.0.0.1"), port=int(os.getenv("PORT", "5000")))
