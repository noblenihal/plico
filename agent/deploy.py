"""Deploys the placement desk agent to Vertex AI Agent Engine (dharam-live, us-central1).

Usage (from agent/, in a venv with requirements.txt installed):
    PLICO_DESK_URL=https://plico-live-....run.app python deploy.py
Credentials come from the "dharam" gcloud configuration, never the machine's default account.
"""
import os
import subprocess

import vertexai
from google.cloud.aiplatform_v1.types.env_var import SecretRef
from google.oauth2.credentials import Credentials
from vertexai import agent_engines

from placement_desk.agent import root_agent

PROJECT = "dharam-live"
LOCATION = "us-central1"
BUCKET = "gs://dharam-live-agent-staging"

token = subprocess.check_output(
    ["gcloud", "auth", "print-access-token"],
    env={**os.environ, "CLOUDSDK_ACTIVE_CONFIG_NAME": "dharam"},
    stderr=subprocess.DEVNULL,
).decode().strip()
vertexai.init(project=PROJECT, location=LOCATION, staging_bucket=BUCKET, credentials=Credentials(token))

with open("requirements.txt") as f:
    requirements = [line.strip() for line in f if line.strip() and not line.startswith("#")]

# UPDATE=<resource name> updates the deployed agent in place, keeping its Gemini Enterprise registration.
target = os.environ.get("UPDATE", "")
make = (lambda **kw: agent_engines.update(resource_name=target, **kw)) if target else agent_engines.create
remote = make(
    agent_engine=agent_engines.AdkApp(agent=root_agent),
    display_name="Plico placement desk",
    description="Who is ready for which placement drive, and booking seats and group sessions after the officer approves.",
    requirements=requirements,
    extra_packages=["placement_desk"],
    env_vars={
        "PLICO_DESK_URL": os.environ["PLICO_DESK_URL"],
        "PLICO_DESK_KEY": SecretRef(secret="plico-desk-key", version="latest"),
    },
    min_instances=0,
    max_instances=2,
)
print("RESOURCE", remote.resource_name)
