"""Profile management and configuration resolution for kctl-pg.

Shared config at ~/.config/kodemeio/config.yaml supports multiple services.
Each kctl-* CLI declares a SERVICE_KEY and reads its own section within a profile.

Config format:
  profiles:
    production:
      postgres:              # <- kctl-pg reads this
        host: 10.0.0.3
        port: 5432
        user: postgres
        password: ${PG_PASSWORD}
        ssh_host: 49.13.14.79
        ssh_port: 22
        ssh_user: root
        ssh_key: ~/.ssh/id_ed25519
        databases:
          - authentik
          - odoo
      authentik:             # <- kctl-ak reads this
        url: https://auth.kodeme.io
        token: <token>

# KCTL-COMMON: extractable
"""

from __future__ import annotations

import os
from pathlib import Path
from typing import Any

import yaml
from pydantic import BaseModel

CONFIG_DIR = Path.home() / ".config" / "kodemeio"
CONFIG_FILE = CONFIG_DIR / "config.yaml"

# This CLI's service key.
SERVICE_KEY = "postgres"


class ServiceConfig(BaseModel):
    """PostgreSQL service config within a profile."""

    host: str = ""
    port: int = 5432
    user: str = "postgres"
    password: str = ""
    ssh_host: str = ""
    ssh_port: int = 22
    ssh_user: str = "root"
    ssh_key: str = "~/.ssh/id_ed25519"
    databases: list[str] = []


class ConfigFile(BaseModel):
    default_profile: str = "default"
    profiles: dict[str, dict[str, Any]] = {}


def load_raw_config() -> dict:
    """Load raw YAML config as dict."""
    if not CONFIG_FILE.exists():
        return {}
    try:
        with open(CONFIG_FILE) as f:
            return yaml.safe_load(f) or {}
    except Exception:
        return {}


def save_raw_config(data: dict) -> None:
    """Save raw dict to config YAML."""
    CONFIG_DIR.mkdir(parents=True, exist_ok=True)
    with open(CONFIG_FILE, "w") as f:
        yaml.dump(data, f, default_flow_style=False, sort_keys=False)


def load_config() -> ConfigFile:
    """Load config file."""
    data = load_raw_config()
    return ConfigFile(
        default_profile=data.get("default_profile", "default"),
        profiles=data.get("profiles", {}),
    )


def _is_service_scoped(profile_data: dict) -> bool:
    """Check if a profile uses service-scoped format (new) vs flat format (old).

    New format: profiles.production.postgres.host
    Old format: profiles.production.host
    """
    for key, val in profile_data.items():
        if isinstance(val, dict) and key not in ("smtp",):
            return True
    return False


def get_service_config(profile_name: str) -> ServiceConfig:
    """Get this CLI's service config from a profile.

    Supports both formats:
    - New (scoped): profiles.<name>.postgres.host
    - Old (flat):   profiles.<name>.host  (backward compat)
    """
    cfg = load_config()
    profile_data = cfg.profiles.get(profile_name, {})

    if not profile_data:
        return ServiceConfig()

    if _is_service_scoped(profile_data):
        svc_data = profile_data.get(SERVICE_KEY, {})
        if isinstance(svc_data, dict):
            return ServiceConfig(**svc_data)
        return ServiceConfig()
    else:
        return ServiceConfig(**{
            k: v for k, v in profile_data.items()
            if k in ServiceConfig.model_fields
        })


def set_service_config(profile_name: str, svc_config: ServiceConfig) -> None:
    """Write this CLI's service config into a profile (always scoped format)."""
    data = load_raw_config()
    if "profiles" not in data:
        data["profiles"] = {}
    if profile_name not in data["profiles"]:
        data["profiles"][profile_name] = {}

    profile = data["profiles"][profile_name]

    # If old flat format, migrate to scoped
    if not _is_service_scoped(profile):
        old_data = dict(profile)
        profile.clear()
        profile[SERVICE_KEY] = old_data

    # Write service config
    svc_data = svc_config.model_dump(exclude_defaults=False)
    # Clean empty optional fields
    if not svc_data.get("databases"):
        svc_data.pop("databases", None)

    profile[SERVICE_KEY] = svc_data
    save_raw_config(data)


def get_profile_names() -> list[str]:
    """Get all profile names."""
    cfg = load_config()
    return list(cfg.profiles.keys())


def get_all_services_in_profile(profile_name: str) -> dict[str, dict]:
    """Get all service configs in a profile (for display)."""
    cfg = load_config()
    profile_data = cfg.profiles.get(profile_name, {})

    if _is_service_scoped(profile_data):
        return {k: v for k, v in profile_data.items() if isinstance(v, dict)}
    else:
        return {SERVICE_KEY: profile_data}


def get_default_profile() -> str:
    """Get the default profile name."""
    cfg = load_config()
    return cfg.default_profile


def set_default_profile(name: str) -> None:
    """Set the default profile."""
    data = load_raw_config()
    data["default_profile"] = name
    save_raw_config(data)


def remove_profile(name: str) -> None:
    """Remove a profile entirely."""
    data = load_raw_config()
    profiles = data.get("profiles", {})
    profiles.pop(name, None)
    if data.get("default_profile") == name:
        data["default_profile"] = next(iter(profiles), "default")
    save_raw_config(data)


def _expand_env(value: str) -> str:
    """Expand ${ENV_VAR} references in config values."""
    if value.startswith("${") and value.endswith("}"):
        env_name = value[2:-1]
        return os.environ.get(env_name, "")
    return value


def resolve_active_profile_name(
    profile_name: str | None = None,
) -> str:
    """Resolve the active profile name from all sources."""
    if profile_name:
        return profile_name
    if env := os.environ.get("KCTL_PG_PROFILE"):
        return env
    return get_default_profile()


def resolve_connection(
    profile_name: str | None = None,
    host_override: str | None = None,
    port_override: int | None = None,
    user_override: str | None = None,
    password_override: str | None = None,
) -> ServiceConfig:
    """Resolve PostgreSQL connection config from all sources.

    Priority:
    1. CLI flags (overrides)
    2. KCTL_PG_* env vars
    3. Standard PG* env vars
    4. Config file profile
    """
    # 4. Config file profile
    pname = resolve_active_profile_name(profile_name)
    svc = get_service_config(pname)

    # Expand env vars in password
    if svc.password:
        svc.password = _expand_env(svc.password)

    # 3. Standard PG env vars
    if env_host := os.environ.get("PGHOST"):
        svc.host = env_host
    if env_port := os.environ.get("PGPORT"):
        svc.port = int(env_port)
    if env_user := os.environ.get("PGUSER"):
        svc.user = env_user
    if env_pass := os.environ.get("PGPASSWORD"):
        svc.password = env_pass

    # 2. KCTL_PG env vars
    if env_host := os.environ.get("KCTL_PG_HOST"):
        svc.host = env_host
    if env_port := os.environ.get("KCTL_PG_PORT"):
        svc.port = int(env_port)
    if env_user := os.environ.get("KCTL_PG_USER"):
        svc.user = env_user
    if env_pass := os.environ.get("KCTL_PG_PASSWORD"):
        svc.password = env_pass
    if env_ssh := os.environ.get("KCTL_PG_SSH_HOST"):
        svc.ssh_host = env_ssh

    # 1. CLI flags
    if host_override:
        svc.host = host_override
    if port_override:
        svc.port = port_override
    if user_override:
        svc.user = user_override
    if password_override:
        svc.password = password_override

    return svc
