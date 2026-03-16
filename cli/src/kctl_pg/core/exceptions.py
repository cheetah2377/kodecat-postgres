"""Custom exception hierarchy for kctl-pg.

# KCTL-COMMON: extractable
"""

from __future__ import annotations


class KctlError(Exception):
    """Base exception for all kctl errors."""


class ConfigError(KctlError):
    """Configuration-related errors."""


class AuthenticationError(KctlError):
    """Database authentication errors."""


class NotFoundError(KctlError):
    """Resource not found."""

    def __init__(self, resource_type: str, identifier: str):
        self.resource_type = resource_type
        self.identifier = identifier
        super().__init__(f"{resource_type} not found: {identifier}")


class DatabaseError(KctlError):
    """SQL / database operation error."""

    def __init__(self, message: str, query: str | None = None):
        self.query = query
        super().__init__(message)


class ConnectionError(KctlError):
    """Cannot connect to PostgreSQL or SSH tunnel."""

    def __init__(self, target: str, cause: Exception | None = None):
        self.target = target
        self.cause = cause
        super().__init__(f"Cannot connect to {target}: {cause}")


class SSHTunnelError(KctlError):
    """SSH tunnel establishment failed."""

    def __init__(self, ssh_host: str, cause: Exception | None = None):
        self.ssh_host = ssh_host
        self.cause = cause
        super().__init__(f"SSH tunnel to {ssh_host} failed: {cause}")
