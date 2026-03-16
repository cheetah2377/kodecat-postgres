"""Typer global callback and shared context.

# KCTL-COMMON: extractable
"""

from __future__ import annotations

from dataclasses import dataclass, field

from kctl_pg.core.client import PostgresClient
from kctl_pg.core.config import resolve_connection
from kctl_pg.core.output import Output


@dataclass
class AppContext:
    """Shared application context passed through Typer's ctx.obj."""

    json_mode: bool = False
    quiet: bool = False
    profile: str | None = None
    host_override: str | None = None
    port_override: int | None = None
    user_override: str | None = None
    password_override: str | None = None
    database: str = "postgres"
    _client: PostgresClient | None = field(default=None, repr=False)
    _output: Output | None = field(default=None, repr=False)

    @property
    def output(self) -> Output:
        if self._output is None:
            self._output = Output(json_mode=self.json_mode, quiet=self.quiet)
        return self._output

    @property
    def client(self) -> PostgresClient:
        if self._client is None:
            config = resolve_connection(
                profile_name=self.profile,
                host_override=self.host_override,
                port_override=self.port_override,
                user_override=self.user_override,
                password_override=self.password_override,
            )
            self._client = PostgresClient(config=config, database=self.database)
            self._client.connect()
        return self._client

    def get_client(self, database: str = "postgres") -> PostgresClient:
        """Get a client connected to a specific database."""
        config = resolve_connection(
            profile_name=self.profile,
            host_override=self.host_override,
            port_override=self.port_override,
            user_override=self.user_override,
            password_override=self.password_override,
        )
        client = PostgresClient(config=config, database=database)
        client.connect()
        return client

    def close(self) -> None:
        if self._client is not None:
            self._client.close()
            self._client = None
