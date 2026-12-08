from typing import Annotated

from fastapi import APIRouter, status
from pydantic import BaseModel, ConfigDict, Field

router = APIRouter(prefix="/v1/rag", tags=["rag"])


class RetrieveRequest(BaseModel):
    model_config = ConfigDict(
        extra="forbid",
        strict=True,
        json_schema_extra={
            "examples": [
                {
                    "knowledge_base": "credit-contracts",
                    "query": "How do I prepay my loan?",
                    "top_k": 5,
                }
            ]
        },
    )

    knowledge_base: Annotated[
        str,
        Field(
            min_length=1,
            max_length=64,
            pattern=r"^[a-z0-9]+(-[a-z0-9]+)*$",
            description="Knowledge base to search: lowercase letters, digits, hyphens.",
        ),
    ]
    query: Annotated[
        str,
        Field(
            min_length=1,
            max_length=2000,
            pattern=r"\S",
            description="Question to retrieve passages for. Must not be blank.",
        ),
    ]
    top_k: Annotated[
        int,
        Field(ge=1, le=20, description="Number of passages to return."),
    ] = 5


class NotImplementedResponse(BaseModel):
    detail: str


@router.post(
    "/retrieve",
    status_code=status.HTTP_501_NOT_IMPLEMENTED,
    response_model=NotImplementedResponse,
)
def retrieve(retrieve_request: RetrieveRequest) -> NotImplementedResponse:
    return NotImplementedResponse(detail="Retrieval is not implemented yet.")
