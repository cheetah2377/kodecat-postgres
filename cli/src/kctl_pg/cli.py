"""Main CLI entry point for kctl-pg."""

from __future__ import annotations

from typing import Annotated, Optional

import typer

from kctl_pg import __version__
from kctl_pg.core.callbacks import AppContext
from kctl_pg.core.exceptions import (
    AuthenticationError,
    ConfigError,
    DatabaseError,
    KctlError,
    SSHTunnelError,
)
from kctl_pg.core.exceptions import ConnectionError as KctlConnectionError

from kctl_pg.commands.config_cmd import app as config_app
from kctl_pg.commands.db import app as db_app
from kctl_pg.commands.users import app as users_app
from kctl_pg.commands.health import app as health_app
from kctl_pg.commands.dashboard import app as dashboard_app
from kctl_pg.commands.query import app as query_app
from kctl_pg.commands.activity import app as activity_app
from kctl_pg.commands.backup import app as backup_app
from kctl_pg.commands.extensions import app as extensions_app
from kctl_pg.commands.maintenance import app as maintenance_app
from kctl_pg.commands.performance import app as performance_app
from kctl_pg.commands.pg_config import app as pg_config_app
from kctl_pg.commands.replication import app as replication_app
from kctl_pg.commands.security import app as security_app
from kctl_pg.commands.stats import app as stats_app
from kctl_pg.commands.tables import app as tables_app
from kctl_pg.commands.indexes import app as indexes_app
from kctl_pg.commands.schemas import app as schemas_app
from kctl_pg.commands.pgbouncer import app as pgbouncer_app
from kctl_pg.commands.lint import app as lint_app
from kctl_pg.commands.automation import app as automation_app
from kctl_pg.commands.dr import app as dr_app
from kctl_pg.commands.pipeline import app as pipeline_app


def version_callback(value: bool) -> None:
    if value:
        typer.echo(f"kctl-pg {__version__}")
        raise typer.Exit()


app = typer.Typer(
    name="kctl-pg",
    help="Kodemeio PostgreSQL CLI - manage PostgreSQL servers via SSH tunnel.",
    no_args_is_help=True,
    rich_markup_mode="rich",
    pretty_exceptions_enable=False,
)


@app.callback()
def main(
    ctx: typer.Context,
    json_output: Annotated[bool, typer.Option("--json", help="Output as JSON")] = False,
    quiet: Annotated[bool, typer.Option("--quiet", "-q", help="Suppress info messages")] = False,
    profile: Annotated[Optional[str], typer.Option("--profile", "-p", help="Config profile name")] = None,
    host: Annotated[Optional[str], typer.Option("--host", "-H", help="PostgreSQL host override")] = None,
    port: Annotated[Optional[int], typer.Option("--port", help="PostgreSQL port override")] = None,
    user: Annotated[Optional[str], typer.Option("--user", "-U", help="PostgreSQL user override")] = None,
    password: Annotated[Optional[str], typer.Option("--password", help="PostgreSQL password override")] = None,
    version: Annotated[
        bool, typer.Option("--version", "-V", callback=version_callback, is_eager=True, help="Show version")
    ] = False,
) -> None:
    """Kodemeio PostgreSQL CLI."""
    ctx.ensure_object(dict)
    ctx.obj = AppContext(
        json_mode=json_output,
        quiet=quiet,
        profile=profile,
        host_override=host,
        port_override=port,
        user_override=user,
        password_override=password,
    )


# Register all command groups
app.add_typer(config_app, name="config")
app.add_typer(db_app, name="db")
app.add_typer(users_app, name="users")
app.add_typer(health_app, name="health")
app.add_typer(dashboard_app, name="dashboard")
app.add_typer(query_app, name="query")
app.add_typer(activity_app, name="activity")
app.add_typer(backup_app, name="backup")
app.add_typer(extensions_app, name="extensions")
app.add_typer(maintenance_app, name="maintenance")
app.add_typer(performance_app, name="performance")
app.add_typer(pg_config_app, name="pg-config")
app.add_typer(replication_app, name="replication")
app.add_typer(security_app, name="security")
app.add_typer(stats_app, name="stats")
app.add_typer(tables_app, name="tables")
app.add_typer(indexes_app, name="indexes")
app.add_typer(schemas_app, name="schemas")
app.add_typer(pgbouncer_app, name="pgbouncer")
app.add_typer(lint_app, name="lint")
app.add_typer(automation_app, name="automation")
app.add_typer(dr_app, name="dr")
app.add_typer(pipeline_app, name="pipeline")


def _run() -> None:
    """Entry point with error handling."""
    try:
        app()
    except SSHTunnelError as e:
        typer.echo(f"SSH tunnel error: {e}", err=True)
        raise typer.Exit(1) from e
    except KctlConnectionError as e:
        typer.echo(f"Connection error: {e}", err=True)
        raise typer.Exit(1) from e
    except AuthenticationError as e:
        typer.echo(f"Auth error: {e}", err=True)
        raise typer.Exit(1) from e
    except DatabaseError as e:
        typer.echo(f"Database error: {e}", err=True)
        raise typer.Exit(1) from e
    except ConfigError as e:
        typer.echo(f"Config error: {e}", err=True)
        raise typer.Exit(1) from e
    except KctlError as e:
        typer.echo(f"Error: {e}", err=True)
        raise typer.Exit(1) from e


if __name__ == "__main__":
    _run()
