import pytest

from app import create_app, MemoryStore


@pytest.fixture
def client():
    app = create_app(store=MemoryStore())
    app.testing = True
    return app.test_client()


def test_health(client):
    assert client.get("/healthz").json == {"status": "ok"}
    assert client.get("/readyz").status_code == 200


def test_create_list_delete(client):
    r = client.post("/api/tasks", json={"title": "learn docker"})
    assert r.status_code == 201
    task_id = r.json["id"]
    assert [t["title"] for t in client.get("/api/tasks").json] == ["learn docker"]
    assert client.delete(f"/api/tasks/{task_id}").status_code == 204
    assert client.get("/api/tasks").json == []


def test_validation(client):
    assert client.post("/api/tasks", json={}).status_code == 400
    assert client.delete("/api/tasks/nope").status_code == 404


def test_metrics(client):
    client.get("/healthz")
    body = client.get("/metrics").data.decode()
    assert "tasky_http_requests_total" in body


def test_version(client):
    body = client.get("/api/version").json
    assert set(body) == {"version", "environment"}
