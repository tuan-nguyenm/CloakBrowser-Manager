"""Static serving for the built React frontend (SPA).

Everything registered here is reachable without authentication: the SPA has to
load before the user can log in, so AuthMiddleware lets non-/api paths through.
That makes containment the only guard, and the handler must never return a file
from outside the build directory.
"""

from __future__ import annotations

import os
from pathlib import Path

from fastapi import FastAPI, HTTPException
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles


def resolve_frontend_file(frontend_dir: Path, request_path: str) -> Path | None:
    """Map a request path to a regular file inside ``frontend_dir``.

    Returns ``None`` when the path does not name such a file, including every
    path that would land outside the build directory: ``..`` segments, absolute
    paths, Windows drive and UNC paths, and symlinks that point back out.
    """
    if not request_path or "\x00" in request_path:
        return None

    root = Path(os.path.realpath(frontend_dir))

    # Lexical check first, so an absolute, drive or UNC path is refused before
    # the filesystem (or, for UNC on Windows, the network) is touched at all.
    candidate = Path(os.path.normpath(os.path.join(root, request_path)))
    if not candidate.is_relative_to(root):
        return None

    # Then follow symlinks, so a link inside the build can't lead back out.
    resolved = Path(os.path.realpath(candidate))
    try:
        if not resolved.is_relative_to(root) or not resolved.is_file():
            return None
    except OSError:
        return None
    return resolved


def mount_frontend(app: FastAPI, frontend_dir: Path) -> None:
    """Register the SPA routes on ``app``.

    Must be called AFTER the API routes so /api/* isn't caught by the SPA.
    """
    app.mount("/assets", StaticFiles(directory=frontend_dir / "assets"), name="assets")

    @app.get("/{full_path:path}")
    async def serve_spa(full_path: str):
        """Serve React SPA — all non-API routes return index.html."""
        if full_path.startswith("api/"):
            raise HTTPException(status_code=404, detail="Not found")
        file_path = resolve_frontend_file(frontend_dir, full_path)
        return FileResponse(file_path or frontend_dir / "index.html")
