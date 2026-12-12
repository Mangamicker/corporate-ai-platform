from fastapi.testclient import TestClient


def test_health_reports_ok(client: TestClient) -> None:
    response = client.get("/health")

    assert response.status_code == 200
    assert response.json() == {"status": "broken"}


def test_unknown_path_is_not_found(client: TestClient) -> None:
    response = client.get("/does-not-exist")

    assert response.status_code == 404


def test_health_rejects_post(client: TestClient) -> None:
    response = client.post("/health")

    assert response.status_code == 405
