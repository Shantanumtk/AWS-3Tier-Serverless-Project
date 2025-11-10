# app/config.py
import os
import json
from functools import lru_cache

import boto3
from pydantic import BaseModel, Field


class DBSettings(BaseModel):
    host: str
    port: int = Field(default=5432)
    username: str
    password: str
    dbname: str


SECRET_NAME_ENV = "DB_SECRET_NAME"
AWS_REGION_ENV = "AWS_REGION"


@lru_cache()
def get_db_settings() -> DBSettings:
    """
    Fetch database connection details from AWS Secrets Manager.
    This is cached per Lambda container (cold start) via lru_cache.
    """
    secret_name = os.getenv(SECRET_NAME_ENV)
    if not secret_name:
        raise RuntimeError(f"{SECRET_NAME_ENV} environment variable not set")

    region_name = os.getenv(AWS_REGION_ENV)
    if not region_name:
        # Lambda normally sets this, but we default to us-west-2 for local/dev.
        region_name = "us-west-2"

    session = boto3.session.Session()
    client = session.client(service_name="secretsmanager", region_name=region_name)

    resp = client.get_secret_value(SecretId=secret_name)
    secret_str = resp.get("SecretString")
    if not secret_str:
        raise RuntimeError(f"SecretString is empty for secret: {secret_name}")

    data = json.loads(secret_str)

    # Expecting keys: host, port, username, password, dbname
    try:
        return DBSettings(
            host=data["host"],
            port=int(data.get("port", 5432)),
            username=data["username"],
            password=data["password"],
            dbname=data["dbname"],
        )
    except KeyError as e:
        raise RuntimeError(f"Missing key in secret JSON: {e}") from e


def get_database_url() -> str:
    """
    Build the SQLAlchemy-compatible database URL.
    Example: postgresql+psycopg2://user:pass@host:5432/dbname
    """
    s = get_db_settings()
    return f"postgresql+psycopg2://{s.username}:{s.password}@{s.host}:{s.port}/{s.dbname}"
