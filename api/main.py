"""beauty_persona backend. The endpoints are in api/routes, one module per area."""

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from api.routes import (
    account,
    content,
    feedback,
    generate,
    growth,
    portfolio,
    profile,
    quiz,
    subscription,
    system,
)

app = FastAPI(title="beauty_persona API", version="0.1.0")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

for area in (
    system,
    content,
    generate,
    quiz,
    growth,
    subscription,
    feedback,
    profile,
    portfolio,
    account,
):
    app.include_router(area.router)


if __name__ == "__main__":
    import uvicorn
    uvicorn.run(app, host="0.0.0.0", port=8000)
