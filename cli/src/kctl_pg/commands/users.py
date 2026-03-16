"""PostgreSQL role/user management commands."""

from __future__ import annotations

import secrets
import string
from typing import Annotated, Optional

import typer

from kctl_pg.core.callbacks import AppContext

app = typer.Typer(help="Manage PostgreSQL roles and users.")


@app.command("list")
def list_(ctx: typer.Context) -> None:
    """List all roles/users."""
    actx: AppContext = ctx.obj
    out = actx.output
    c = actx.client

    rows_data = c.fetchall("""
        SELECT
            r.rolname AS name,
            r.rolsuper AS superuser,
            r.rolinherit AS inherit,
            r.rolcreaterole AS createrole,
            r.rolcreatedb AS createdb,
            r.rolcanlogin AS login,
            r.rolreplication AS replication,
            r.rolconnlimit AS conn_limit,
            COALESCE(
                (SELECT string_agg(b.rolname, ', ' ORDER BY b.rolname)
                 FROM pg_auth_members m
                 JOIN pg_roles b ON m.roleid = b.oid
                 WHERE m.member = r.oid),
                ''
            ) AS member_of
        FROM pg_roles r
        WHERE r.rolname !~ '^pg_'
        ORDER BY r.rolname
    """)

    def _flags(r: dict) -> str:
        flags = []
        if r["superuser"]:
            flags.append("S")
        if r["login"]:
            flags.append("L")
        if r["createdb"]:
            flags.append("C")
        if r["createrole"]:
            flags.append("R")
        if r["replication"]:
            flags.append("P")
        return "".join(flags)

    rows = [
        [r["name"], _flags(r), r["member_of"] or "-", str(r["conn_limit"]) if r["conn_limit"] >= 0 else "-"]
        for r in rows_data
    ]

    out.table(
        "Roles  (S=super L=login C=createdb R=createrole P=replication)",
        [("Name", "cyan"), ("Flags", ""), ("Member Of", "dim"), ("Conn Limit", "")],
        rows,
        data_for_json=rows_data,
    )


@app.command()
def create(
    ctx: typer.Context,
    name: Annotated[str, typer.Argument(help="Role name")],
    password: Annotated[Optional[str], typer.Option("--password", help="Password (auto-generated if omitted)")] = None,
    login: Annotated[bool, typer.Option("--login/--no-login", help="Allow login")] = True,
    createdb: Annotated[bool, typer.Option("--createdb", help="Allow creating databases")] = False,
    superuser: Annotated[bool, typer.Option("--superuser", help="Superuser role")] = False,
) -> None:
    """Create a new role/user."""
    actx: AppContext = ctx.obj
    out = actx.output
    c = actx.client

    exists = c.fetchval("SELECT 1 FROM pg_roles WHERE rolname = %s", (name,))
    if exists:
        out.error(f"Role '{name}' already exists")
        raise typer.Exit(1)

    generated = False
    if password is None:
        password = _generate_password()
        generated = True

    opts = []
    if login:
        opts.append("LOGIN")
    if createdb:
        opts.append("CREATEDB")
    if superuser:
        opts.append("SUPERUSER")

    opts_str = " ".join(opts)
    c.execute(f"CREATE ROLE {_quote_ident(name)} {opts_str} PASSWORD %s", (password,))

    out.success(f"Role '{name}' created")
    if generated:
        out.kv("Generated password", password)
    out.kv("Login", str(login))
    if createdb:
        out.kv("CreateDB", "yes")
    if superuser:
        out.kv("Superuser", "yes")


@app.command()
def drop(
    ctx: typer.Context,
    name: Annotated[str, typer.Argument(help="Role name")],
    force: Annotated[bool, typer.Option("--force", help="Skip confirmation")] = False,
) -> None:
    """Drop a role/user."""
    actx: AppContext = ctx.obj
    out = actx.output
    c = actx.client

    exists = c.fetchval("SELECT 1 FROM pg_roles WHERE rolname = %s", (name,))
    if not exists:
        out.error(f"Role '{name}' does not exist")
        raise typer.Exit(1)

    if name in ("postgres",):
        out.error(f"Cannot drop system role '{name}'")
        raise typer.Exit(1)

    if not force:
        if not typer.confirm(f"Drop role '{name}'? This cannot be undone"):
            raise typer.Exit(0)

    c.execute(f"DROP ROLE {_quote_ident(name)}")
    out.success(f"Role '{name}' dropped")


@app.command()
def password(
    ctx: typer.Context,
    name: Annotated[str, typer.Argument(help="Role name")],
    new_password: Annotated[Optional[str], typer.Option("--password", help="New password (auto-generated if omitted)")] = None,
) -> None:
    """Set or reset a role's password."""
    actx: AppContext = ctx.obj
    out = actx.output
    c = actx.client

    exists = c.fetchval("SELECT 1 FROM pg_roles WHERE rolname = %s", (name,))
    if not exists:
        out.error(f"Role '{name}' does not exist")
        raise typer.Exit(1)

    generated = False
    if new_password is None:
        new_password = _generate_password()
        generated = True

    c.execute(f"ALTER ROLE {_quote_ident(name)} PASSWORD %s", (new_password,))
    out.success(f"Password updated for '{name}'")
    if generated:
        out.kv("Generated password", new_password)


@app.command()
def get(
    ctx: typer.Context,
    name: Annotated[str, typer.Argument(help="Role name")],
) -> None:
    """Show detailed role info."""
    actx: AppContext = ctx.obj
    out = actx.output
    c = actx.client

    role = c.fetchone("""
        SELECT
            r.rolname AS name,
            r.rolsuper AS superuser,
            r.rolinherit AS inherit,
            r.rolcreaterole AS createrole,
            r.rolcreatedb AS createdb,
            r.rolcanlogin AS login,
            r.rolreplication AS replication,
            r.rolconnlimit AS conn_limit,
            r.rolvaliduntil AS valid_until
        FROM pg_roles r
        WHERE r.rolname = %s
    """, (name,))

    if not role:
        out.error(f"Role '{name}' not found")
        raise typer.Exit(1)

    # Get group memberships
    memberships = c.fetchall("""
        SELECT b.rolname
        FROM pg_auth_members m
        JOIN pg_roles b ON m.roleid = b.oid
        WHERE m.member = (SELECT oid FROM pg_roles WHERE rolname = %s)
        ORDER BY b.rolname
    """, (name,))

    # Get owned databases
    owned_dbs = c.fetchall("""
        SELECT datname FROM pg_database
        WHERE datdba = (SELECT oid FROM pg_roles WHERE rolname = %s)
        ORDER BY datname
    """, (name,))

    sections = [
        ("Role", [
            ("Name", role["name"]),
            ("Superuser", str(role["superuser"])),
            ("Login", str(role["login"])),
            ("CreateDB", str(role["createdb"])),
            ("CreateRole", str(role["createrole"])),
            ("Replication", str(role["replication"])),
            ("Inherit", str(role["inherit"])),
            ("Conn Limit", str(role["conn_limit"]) if role["conn_limit"] >= 0 else "unlimited"),
            ("Valid Until", str(role["valid_until"]) if role["valid_until"] else "no expiry"),
        ]),
        ("Memberships", [
            (m["rolname"], "") for m in memberships
        ] or [("(none)", "")]),
        ("Owned Databases", [
            (d["datname"], "") for d in owned_dbs
        ] or [("(none)", "")]),
    ]

    out.detail(f"Role: {name}", sections, data_for_json={
        **role,
        "member_of": [m["rolname"] for m in memberships],
        "owned_databases": [d["datname"] for d in owned_dbs],
    })


@app.command()
def grant(
    ctx: typer.Context,
    role: Annotated[str, typer.Argument(help="Role to grant")],
    to: Annotated[str, typer.Option("--to", help="Target role to receive the grant")],
) -> None:
    """Grant a role to another role."""
    actx: AppContext = ctx.obj
    out = actx.output
    c = actx.client

    c.execute(f"GRANT {_quote_ident(role)} TO {_quote_ident(to)}")
    out.success(f"Granted '{role}' to '{to}'")


@app.command()
def revoke(
    ctx: typer.Context,
    role: Annotated[str, typer.Argument(help="Role to revoke")],
    from_: Annotated[str, typer.Option("--from", help="Target role to revoke from")],
) -> None:
    """Revoke a role from another role."""
    actx: AppContext = ctx.obj
    out = actx.output
    c = actx.client

    c.execute(f"REVOKE {_quote_ident(role)} FROM {_quote_ident(from_)}")
    out.success(f"Revoked '{role}' from '{from_}'")


def _quote_ident(name: str) -> str:
    """Quote a SQL identifier safely."""
    return '"' + name.replace('"', '""') + '"'


def _generate_password(length: int = 24) -> str:
    """Generate a secure random password."""
    alphabet = string.ascii_letters + string.digits
    return "".join(secrets.choice(alphabet) for _ in range(length))
