from fastapi import FastAPI

from api.health import router as health_router

app = FastAPI(title="Corporate AI Platform", version="0.1.0")
app.include_router(health_router)
