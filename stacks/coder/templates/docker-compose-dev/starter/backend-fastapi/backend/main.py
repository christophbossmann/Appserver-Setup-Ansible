"""Starter backend (FastAPI): two API calls — edit freely, it is your project now."""
import os

import psycopg
from fastapi import FastAPI

app = FastAPI()


@app.get("/api/hello")
def hello():
    return {"message": "Hello from FastAPI"}


@app.get("/api/db")
def db():
    # the connection comes from PGHOST, PGUSER, PGPASSWORD, PGDATABASE (compose.yaml)
    if not os.environ.get("PGHOST"):
        return {"database": "none"}
    with psycopg.connect(connect_timeout=5) as conn:
        version, now, greeting = conn.execute(
            # table greeting: created by the Liquibase changeset db/changelog/001-greeting.sql
            "SELECT version(), now(), (SELECT message FROM greeting ORDER BY id LIMIT 1)"
        ).fetchone()
    return {"database": "postgres", "greeting": greeting, "version": version, "time": now.isoformat()}
