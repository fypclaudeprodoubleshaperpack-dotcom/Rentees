"""Test setup: every test run uses a fresh SQLite test database."""
import os
import sys
from pathlib import Path

SERVER = Path(__file__).parent.parent
sys.path.insert(0, str(SERVER))
os.chdir(SERVER)

# use TEST_DATABASE_URL to run the tests on PostgreSQL instead
os.environ["DATABASE_URL"] = os.getenv("TEST_DATABASE_URL", "sqlite:///test.db")
if os.environ["DATABASE_URL"] == "sqlite:///test.db" and Path("test.db").exists():
    Path("test.db").unlink()

import pytest
from fastapi.testclient import TestClient

from main import app


@pytest.fixture(scope="session")
def client():
    with TestClient(app) as c:
        yield c


def login(client, email):
    r = client.post("/api/auth/login", json={"email": email, "password": "Demo@1234"})
    assert r.status_code == 200, r.text
    return r.json()


@pytest.fixture(scope="session")
def owner(client):
    return {"Authorization": "Bearer " + login(client, "owner@demo.test")["access_token"]}


@pytest.fixture(scope="session")
def renter(client):
    return {"Authorization": "Bearer " + login(client, "renter@demo.test")["access_token"]}


@pytest.fixture(scope="session")
def bilal(client):
    return {"Authorization": "Bearer " + login(client, "bilal@demo.test")["access_token"]}
