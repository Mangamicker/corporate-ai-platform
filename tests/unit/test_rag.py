import json
from typing import Any

import pytest
from fastapi.testclient import TestClient

RETRIEVE_URL = "/v1/rag/retrieve"
KNOWLEDGE_BASE = "credit-contracts"
QUERY = "How do I prepay my loan?"


@pytest.mark.parametrize(
    "body",
    [
        pytest.param({"knowledge_base": KNOWLEDGE_BASE, "query": QUERY}, id="default"),
        pytest.param(
            {"knowledge_base": KNOWLEDGE_BASE, "query": QUERY, "top_k": 5},
            id="top_k-5",
        ),
    ],
)
def test_valid_request_is_not_implemented(
    client: TestClient, body: dict[str, Any]
) -> None:
    response = client.post(RETRIEVE_URL, json=body)

    assert response.status_code == 501
    assert response.json() == {"detail": "Retrieval is not implemented yet."}


@pytest.mark.parametrize(
    ("content", "expected_errors"),
    [
        pytest.param(
            json.dumps({"knowledge_base": KNOWLEDGE_BASE, "query": ""}),
            [(("body", "query"), "string_too_short")],
            id="empty-query",
        ),
        pytest.param(
            json.dumps({"knowledge_base": KNOWLEDGE_BASE, "query": "   "}),
            [(("body", "query"), "string_pattern_mismatch")],
            id="blank-query",
        ),
        pytest.param(
            json.dumps({"knowledge_base": KNOWLEDGE_BASE}),
            [(("body", "query"), "missing")],
            id="missing-query",
        ),
        pytest.param(
            json.dumps({"knowledge_base": KNOWLEDGE_BASE, "query": "a" * 2001}),
            [(("body", "query"), "string_too_long")],
            id="query-too-long",
        ),
        pytest.param(
            json.dumps({"query": QUERY}),
            [(("body", "knowledge_base"), "missing")],
            id="missing-knowledge-base",
        ),
        pytest.param(
            json.dumps({"knowledge_base": "Credit_Contracts", "query": QUERY}),
            [(("body", "knowledge_base"), "string_pattern_mismatch")],
            id="invalid-knowledge-base",
        ),
        pytest.param(
            json.dumps({"knowledge_base": KNOWLEDGE_BASE, "query": QUERY, "top_k": 0}),
            [(("body", "top_k"), "greater_than_equal")],
            id="top_k-zero",
        ),
        pytest.param(
            json.dumps({"knowledge_base": KNOWLEDGE_BASE, "query": QUERY, "top_k": 21}),
            [(("body", "top_k"), "less_than_equal")],
            id="top_k-above-maximum",
        ),
        pytest.param(
            json.dumps(
                {"knowledge_base": KNOWLEDGE_BASE, "query": QUERY, "top_k": "5"}
            ),
            [(("body", "top_k"), "int_type")],
            id="top_k-string",
        ),
        pytest.param(
            json.dumps(
                {"knowledge_base": KNOWLEDGE_BASE, "query": QUERY, "top_k": 5.5}
            ),
            [(("body", "top_k"), "int_type")],
            id="top_k-not-whole",
        ),
        pytest.param(
            json.dumps({"knowledge_base": KNOWLEDGE_BASE, "query": QUERY, "topk": 3}),
            [(("body", "topk"), "extra_forbidden")],
            id="unknown-field",
        ),
        pytest.param(
            "{not json",
            [(("body", 1), "json_invalid")],
            id="invalid-json",
        ),
    ],
)
def test_invalid_request_is_rejected(
    client: TestClient,
    content: str,
    expected_errors: list[tuple[tuple[str | int, ...], str]],
) -> None:
    response = client.post(
        RETRIEVE_URL,
        content=content,
        headers={"Content-Type": "application/json"},
    )

    assert response.status_code == 422
    errors = [
        (tuple(error["loc"]), error["type"]) for error in response.json()["detail"]
    ]
    assert errors == expected_errors
