"""Tests for the static frontend routes (SPA shell and build files).

These routes are served without authentication, so the tests pin down that a
request can only ever be answered from inside the build directory.
"""

from __future__ import annotations

from pathlib import Path
from urllib.parse import quote

import pytest
from fastapi import FastAPI
from starlette.testclient import TestClient

from backend.frontend_static import mount_frontend, resolve_frontend_file

INDEX = "<!doctype html><title>spa</title>"
SECRET = '{"license_key": "outside-the-build"}'


# ── Fixtures ─────────────────────────────────────────────────────────────────


@pytest.fixture()
def dist(tmp_path: Path) -> Path:
    """A built frontend with a data directory elsewhere in the same tree."""
    dist = tmp_path / "app" / "frontend" / "dist"
    (dist / "assets").mkdir(parents=True)
    (dist / "index.html").write_text(INDEX)
    (dist / "favicon.svg").write_text("<svg/>")
    (dist / "assets" / "app.js").write_text("console.log(1)")
    (tmp_path / "data").mkdir()
    (tmp_path / "data" / "settings.json").write_text(SECRET)
    return dist


@pytest.fixture()
def secret(dist: Path) -> Path:
    """A file outside the build that must never be served."""
    return dist.parents[2] / "data" / "settings.json"


@pytest.fixture()
def client(dist: Path):
    app = FastAPI()
    mount_frontend(app, dist)
    with TestClient(app) as test_client:
        yield test_client


def _symlink(link: Path, target: Path) -> None:
    try:
        link.symlink_to(target, target_is_directory=target.is_dir())
    except (OSError, NotImplementedError):
        pytest.skip("symlinks are not available on this host")


# ── resolve_frontend_file ────────────────────────────────────────────────────


@pytest.mark.parametrize("request_path", [
    "favicon.svg",
    "assets/app.js",
    "./favicon.svg",
    "assets/../favicon.svg",
])
def test_files_inside_the_build_resolve(dist: Path, request_path: str):
    resolved = resolve_frontend_file(dist, request_path)
    assert resolved == (dist / request_path).resolve()
    assert resolved.is_file()


@pytest.mark.parametrize("request_path", [
    "",
    ".",
    "assets",
    "missing.js",
    "assets/missing.js",
    "favicon.svg\x00.png",
])
def test_non_files_resolve_to_nothing(dist: Path, request_path: str):
    assert resolve_frontend_file(dist, request_path) is None


@pytest.mark.parametrize("request_path", [
    "../../../data/settings.json",
    "./../../../data/settings.json",
    "assets/../../../../data/settings.json",
    "../dist/../../../data/settings.json",
    "..\\..\\..\\data\\settings.json",
])
def test_paths_leaving_the_build_resolve_to_nothing(dist: Path, secret: Path, request_path: str):
    assert secret.is_file()
    assert resolve_frontend_file(dist, request_path) is None


def test_absolute_paths_resolve_to_nothing(dist: Path, secret: Path):
    # "//etc/x" reaches the handler as "/etc/x", and "/C:/x" as "C:/x". Joining either
    # onto the build directory replaces it instead of extending it.
    assert resolve_frontend_file(dist, str(secret)) is None
    assert resolve_frontend_file(dist, secret.as_posix()) is None


def test_sibling_directory_sharing_the_name_prefix_is_outside(dist: Path):
    sibling = dist.parent / "dist-backup"
    sibling.mkdir()
    (sibling / "index.html").write_text("other")
    assert resolve_frontend_file(dist, "../dist-backup/index.html") is None


def test_symlink_to_a_file_outside_the_build_is_not_followed(dist: Path, secret: Path):
    _symlink(dist / "leak.json", secret)
    assert resolve_frontend_file(dist, "leak.json") is None


def test_symlink_to_a_directory_outside_the_build_is_not_followed(dist: Path, secret: Path):
    _symlink(dist / "data", secret.parent)
    assert resolve_frontend_file(dist, "data/settings.json") is None


def test_symlink_staying_inside_the_build_resolves(dist: Path):
    _symlink(dist / "icon.svg", dist / "favicon.svg")
    assert resolve_frontend_file(dist, "icon.svg") == (dist / "favicon.svg").resolve()


def test_build_directory_reached_through_a_symlink_still_resolves(dist: Path):
    link = dist.parents[2] / "current"
    _symlink(link, dist)
    assert resolve_frontend_file(link, "favicon.svg") == (dist / "favicon.svg").resolve()


# ── Routes ───────────────────────────────────────────────────────────────────


def test_root_serves_the_spa_shell(client: TestClient):
    resp = client.get("/")
    assert resp.status_code == 200
    assert resp.text == INDEX


def test_build_files_are_served(client: TestClient):
    assert client.get("/favicon.svg").text == "<svg/>"
    assert client.get("/assets/app.js").text == "console.log(1)"


def test_client_side_routes_fall_back_to_the_spa_shell(client: TestClient):
    resp = client.get("/profiles/abc/settings")
    assert resp.status_code == 200
    assert resp.text == INDEX


def test_unknown_api_paths_are_not_swallowed_by_the_spa(client: TestClient):
    assert client.get("/api/nope").status_code == 404


@pytest.mark.parametrize("url", [
    "/%2e%2e/%2e%2e/%2e%2e/data/settings.json",
    "/..%2f..%2f..%2fdata%2fsettings.json",
    "/%2e%2e%2f%2e%2e%2f%2e%2e%2fdata%2fsettings.json",
    "/..%5c..%5c..%5cdata%5csettings.json",
])
def test_encoded_traversal_gets_the_spa_shell(client: TestClient, secret: Path, url: str):
    assert secret.is_file()
    resp = client.get(url)
    assert resp.status_code == 200
    assert resp.text == INDEX


def test_absolute_path_request_gets_the_spa_shell(client: TestClient, secret: Path):
    # Percent-encoding the whole path yields "/%2Fhome%2F..." on POSIX and "/C%3A%2F..."
    # on Windows, both of which decode to an absolute path in the route parameter.
    resp = client.get("/" + quote(secret.as_posix(), safe=""))
    assert resp.status_code == 200
    assert resp.text == INDEX


def test_traversal_through_the_assets_mount_is_refused(client: TestClient):
    resp = client.get("/assets/..%2f..%2f..%2f..%2fdata%2fsettings.json")
    assert resp.status_code == 404
