"""Performance monitoring commands: overview, slow queries, stats, cache, locks, etc."""

from __future__ import annotations

from typing import Annotated, Optional

import typer

from kctl_pg.core.callbacks import AppContext
from kctl_pg.core.exceptions import DatabaseError

app = typer.Typer(help="Performance monitoring and diagnostics.")


def _format_ts(ts: object) -> str:
    """Format a timestamp for display, returning '-' for None."""
    if ts is None:
        return "-"
    return str(ts).split(".")[0]


def _format_duration(val: object) -> str:
    """Format a duration/interval for display."""
    if val is None:
        return "-"
    return str(val).split(".")[0]


def _format_pct(val: object) -> str:
    """Format a percentage value."""
    if val is None:
        return "-"
    return f"{val}%"


@app.command()
def overview(
    ctx: typer.Context,
    database: Annotated[Optional[str], typer.Option("--db", "-d", help="Filter by database")] = None,
) -> None:
    """Show performance overview: cache hits, transactions, connections, DB sizes."""
    actx: AppContext = ctx.obj
    out = actx.output
    c = actx.client

    # Database stats
    sql = """
        SELECT
            datname,
            numbackends AS connections,
            xact_commit AS commits,
            xact_rollback AS rollbacks,
            blks_read,
            blks_hit,
            CASE
                WHEN blks_hit + blks_read = 0 THEN 0
                ELSE round(100.0 * blks_hit / (blks_hit + blks_read), 2)
            END AS cache_hit_ratio,
            tup_returned,
            tup_fetched,
            tup_inserted,
            tup_updated,
            tup_deleted,
            pg_size_pretty(pg_database_size(datname)) AS size
        FROM pg_stat_database
        WHERE datname NOT LIKE 'template%%'
    """
    params: list = []
    if database:
        sql += " AND datname = %s"
        params.append(database)
    sql += " ORDER BY pg_database_size(datname) DESC"

    rows_data = c.fetchall(sql, tuple(params) if params else None)

    if not rows_data:
        out.info("No databases found")
        return

    # Connection usage
    max_conns = c.fetchval("SELECT setting::int FROM pg_settings WHERE name = 'max_connections'")
    total_conns = c.fetchval("SELECT count(*) FROM pg_stat_activity WHERE backend_type = 'client backend'")

    # Summary section
    total_commits = sum(r["commits"] for r in rows_data)
    total_rollbacks = sum(r["rollbacks"] for r in rows_data)
    total_hits = sum(r["blks_hit"] for r in rows_data)
    total_reads = sum(r["blks_read"] for r in rows_data)
    overall_ratio = round(100.0 * total_hits / (total_hits + total_reads), 2) if (total_hits + total_reads) > 0 else 0

    sections = [
        (
            "Connections",
            [
                ("Used / Max", f"{total_conns} / {max_conns}"),
                ("Usage %", f"{round(100.0 * total_conns / max_conns, 1)}%" if max_conns else "-"),
            ],
        ),
        (
            "Transactions (cumulative)",
            [
                ("Commits", f"{total_commits:,}"),
                ("Rollbacks", f"{total_rollbacks:,}"),
                (
                    "Rollback Ratio",
                    f"{round(100.0 * total_rollbacks / (total_commits + total_rollbacks), 2)}%"
                    if (total_commits + total_rollbacks) > 0
                    else "0%",
                ),
            ],
        ),
        (
            "Buffer Cache",
            [
                ("Overall Hit Ratio", f"{overall_ratio}%"),
                ("Blocks Hit", f"{total_hits:,}"),
                ("Blocks Read", f"{total_reads:,}"),
            ],
        ),
    ]

    json_data = {
        "connections": {"used": total_conns, "max": max_conns},
        "transactions": {"commits": total_commits, "rollbacks": total_rollbacks},
        "cache": {"hit_ratio": overall_ratio, "blks_hit": total_hits, "blks_read": total_reads},
        "databases": rows_data,
    }

    out.detail("Performance Overview", sections, data_for_json=json_data)

    # Per-database table
    rows = [
        [
            r["datname"],
            r["size"],
            str(r["connections"]),
            f"{r['cache_hit_ratio']}%",
            f"{r['commits']:,}",
            f"{r['rollbacks']:,}",
        ]
        for r in rows_data
    ]

    out.table(
        "Per-Database Stats",
        [
            ("Database", "cyan"),
            ("Size", "green"),
            ("Conns", ""),
            ("Cache Hit %", "yellow"),
            ("Commits", ""),
            ("Rollbacks", "red"),
        ],
        rows,
        data_for_json=rows_data,
    )


@app.command("slow-queries")
def slow_queries(
    ctx: typer.Context,
    database: Annotated[Optional[str], typer.Option("--db", "-d", help="Filter by database")] = None,
    min_duration: Annotated[float, typer.Option("--min-duration", help="Minimum mean duration in ms")] = 0,
    limit: Annotated[int, typer.Option("--limit", "-n", help="Number of queries to show")] = 20,
) -> None:
    """Show slowest queries from pg_stat_statements."""
    actx: AppContext = ctx.obj
    out = actx.output
    c = actx.client

    # Check if pg_stat_statements is available
    ext = c.fetchval("SELECT 1 FROM pg_extension WHERE extname = 'pg_stat_statements'")
    if not ext:
        out.warn("pg_stat_statements extension is not installed.")
        out.info("Install it with: kctl-pg extensions install pg_stat_statements")
        return

    sql = """
        SELECT
            d.datname AS database,
            s.calls,
            round(s.total_exec_time::numeric, 2) AS total_time_ms,
            round(s.mean_exec_time::numeric, 2) AS mean_time_ms,
            round(s.min_exec_time::numeric, 2) AS min_time_ms,
            round(s.max_exec_time::numeric, 2) AS max_time_ms,
            s.rows,
            left(s.query, 120) AS query
        FROM pg_stat_statements s
        JOIN pg_database d ON d.oid = s.dbid
        WHERE s.calls > 0
    """
    params: list = []

    if database:
        sql += " AND d.datname = %s"
        params.append(database)
    if min_duration > 0:
        sql += " AND s.mean_exec_time >= %s"
        params.append(min_duration)

    sql += " ORDER BY s.mean_exec_time DESC LIMIT %s"
    params.append(limit)

    try:
        rows_data = c.fetchall(sql, tuple(params))
    except DatabaseError:
        out.error(
            "Failed to query pg_stat_statements. The extension may need to be loaded in shared_preload_libraries."
        )
        return

    if not rows_data:
        out.info("No queries found matching criteria")
        return

    rows = [
        [
            r["database"],
            str(r["calls"]),
            f"{r['mean_time_ms']} ms",
            f"{r['total_time_ms']} ms",
            f"{r['min_time_ms']}",
            f"{r['max_time_ms']}",
            str(r["rows"]),
            r["query"][:80] if r["query"] else "-",
        ]
        for r in rows_data
    ]

    out.table(
        f"Slowest Queries (top {limit})",
        [
            ("Database", "cyan"),
            ("Calls", ""),
            ("Mean Time", "yellow"),
            ("Total Time", "red"),
            ("Min (ms)", "dim"),
            ("Max (ms)", "dim"),
            ("Rows", ""),
            ("Query", "dim"),
        ],
        rows,
        data_for_json=rows_data,
    )


@app.command("table-stats")
def table_stats(
    ctx: typer.Context,
    database: Annotated[str, typer.Option("--db", "-d", help="Target database")] = "postgres",
    top: Annotated[int, typer.Option("--top", "-n", help="Number of tables to show")] = 30,
) -> None:
    """Show table-level statistics: scans, tuples, vacuum/analyze times."""
    actx: AppContext = ctx.obj
    out = actx.output

    c = actx.get_client(database=database)
    try:
        rows_data = c.fetchall(
            """
            SELECT
                schemaname || '.' || relname AS table_name,
                seq_scan,
                seq_tup_read,
                idx_scan,
                idx_tup_fetch,
                n_live_tup,
                n_dead_tup,
                last_vacuum,
                last_autovacuum,
                last_analyze,
                last_autoanalyze,
                pg_size_pretty(pg_total_relation_size(relid)) AS total_size
            FROM pg_stat_user_tables
            ORDER BY pg_total_relation_size(relid) DESC
            LIMIT %s
        """,
            (top,),
        )
    finally:
        c.close()

    if not rows_data:
        out.info(f"No user tables found in '{database}'")
        return

    rows = [
        [
            r["table_name"],
            r["total_size"],
            str(r["seq_scan"] or 0),
            str(r["idx_scan"] or 0),
            str(r["n_live_tup"]),
            str(r["n_dead_tup"]),
            _format_ts(r["last_vacuum"] or r["last_autovacuum"]),
            _format_ts(r["last_analyze"] or r["last_autoanalyze"]),
        ]
        for r in rows_data
    ]

    out.table(
        f"Table Statistics — {database} (top {top})",
        [
            ("Table", "cyan"),
            ("Size", "green"),
            ("Seq Scans", "yellow"),
            ("Idx Scans", ""),
            ("Live Tuples", ""),
            ("Dead Tuples", "red"),
            ("Last Vacuum", "dim"),
            ("Last Analyze", "dim"),
        ],
        rows,
        data_for_json=rows_data,
    )


@app.command("index-usage")
def index_usage(
    ctx: typer.Context,
    database: Annotated[str, typer.Option("--db", "-d", help="Target database")] = "postgres",
    min_size: Annotated[str, typer.Option("--min-size", help="Minimum index size (e.g. '1 MB')")] = "0",
) -> None:
    """Show index usage statistics and identify unused indexes."""
    actx: AppContext = ctx.obj
    out = actx.output

    c = actx.get_client(database=database)
    try:
        rows_data = c.fetchall(
            """
            SELECT
                s.schemaname || '.' || s.relname AS table_name,
                s.indexrelname AS index_name,
                s.idx_scan AS scans,
                pg_size_pretty(pg_relation_size(s.indexrelid)) AS index_size,
                pg_relation_size(s.indexrelid) AS index_size_bytes,
                CASE
                    WHEN s.idx_scan = 0 THEN 'UNUSED'
                    WHEN s.idx_scan < 10 THEN 'RARELY'
                    ELSE 'ACTIVE'
                END AS usage
            FROM pg_stat_user_indexes s
            WHERE pg_relation_size(s.indexrelid) >= pg_size_bytes(%s)
            ORDER BY s.idx_scan ASC, pg_relation_size(s.indexrelid) DESC
        """,
            (min_size,),
        )
    finally:
        c.close()

    if not rows_data:
        out.info(f"No indexes found in '{database}'")
        return

    unused_count = sum(1 for r in rows_data if r["usage"] == "UNUSED")

    rows = [
        [
            r["table_name"],
            r["index_name"],
            str(r["scans"]),
            r["index_size"],
            _usage_style(r["usage"]),
        ]
        for r in rows_data
    ]

    out.table(
        f"Index Usage — {database} ({unused_count} unused)",
        [
            ("Table", "cyan"),
            ("Index", ""),
            ("Scans", ""),
            ("Size", "green"),
            ("Usage", ""),
        ],
        rows,
        data_for_json=rows_data,
    )


@app.command()
def cache(
    ctx: typer.Context,
    database: Annotated[Optional[str], typer.Option("--db", "-d", help="Filter by database")] = None,
) -> None:
    """Show buffer cache hit ratio per database."""
    actx: AppContext = ctx.obj
    out = actx.output
    c = actx.client

    sql = """
        SELECT
            datname,
            blks_hit,
            blks_read,
            CASE
                WHEN blks_hit + blks_read = 0 THEN 0
                ELSE round(100.0 * blks_hit / (blks_hit + blks_read), 2)
            END AS hit_ratio
        FROM pg_stat_database
        WHERE datname NOT LIKE 'template%%'
    """
    params: list = []
    if database:
        sql += " AND datname = %s"
        params.append(database)
    sql += " ORDER BY blks_hit + blks_read DESC"

    rows_data = c.fetchall(sql, tuple(params) if params else None)

    if not rows_data:
        out.info("No databases found")
        return

    rows = [
        [
            r["datname"],
            _cache_ratio_style(r["hit_ratio"]),
            f"{r['blks_hit']:,}",
            f"{r['blks_read']:,}",
        ]
        for r in rows_data
    ]

    out.table(
        "Buffer Cache Hit Ratio",
        [
            ("Database", "cyan"),
            ("Hit Ratio", ""),
            ("Blocks Hit", "green"),
            ("Blocks Read", "red"),
        ],
        rows,
        data_for_json=rows_data,
    )


@app.command()
def locks(
    ctx: typer.Context,
    database: Annotated[Optional[str], typer.Option("--db", "-d", help="Filter by database")] = None,
) -> None:
    """Show all current locks with details."""
    actx: AppContext = ctx.obj
    out = actx.output
    c = actx.client

    sql = """
        SELECT
            l.pid,
            a.datname AS database,
            a.usename AS user,
            l.locktype,
            l.mode,
            l.granted,
            COALESCE(l.relation::regclass::text, '') AS relation,
            a.state,
            now() - a.query_start AS duration,
            left(a.query, 100) AS query
        FROM pg_locks l
        JOIN pg_stat_activity a ON a.pid = l.pid
        WHERE a.backend_type = 'client backend'
    """
    params: list = []
    if database:
        sql += " AND a.datname = %s"
        params.append(database)
    sql += " ORDER BY l.granted, a.query_start"

    rows_data = c.fetchall(sql, tuple(params) if params else None)

    if not rows_data:
        out.success("No locks found")
        return

    rows = [
        [
            str(r["pid"]),
            r["database"] or "-",
            r["user"] or "-",
            r["locktype"],
            r["mode"],
            "[green]yes[/green]" if r["granted"] else "[red]WAITING[/red]",
            r["relation"] or "-",
            _format_duration(r["duration"]),
            (r["query"] or "-")[:60],
        ]
        for r in rows_data
    ]

    waiting = sum(1 for r in rows_data if not r["granted"])
    title = f"Current Locks ({len(rows_data)} total, {waiting} waiting)"

    out.table(
        title,
        [
            ("PID", ""),
            ("Database", "cyan"),
            ("User", ""),
            ("Type", ""),
            ("Mode", "yellow"),
            ("Granted", ""),
            ("Relation", "dim"),
            ("Duration", ""),
            ("Query", "dim"),
        ],
        rows,
        data_for_json=rows_data,
    )


@app.command()
def connections(
    ctx: typer.Context,
    database: Annotated[Optional[str], typer.Option("--db", "-d", help="Filter by database")] = None,
) -> None:
    """Show connection statistics: max, by state, per-database breakdown."""
    actx: AppContext = ctx.obj
    out = actx.output
    c = actx.client

    max_conns = c.fetchval("SELECT setting::int FROM pg_settings WHERE name = 'max_connections'")
    reserved = c.fetchval("SELECT setting::int FROM pg_settings WHERE name = 'superuser_reserved_connections'")

    # By state
    state_data = c.fetchall("""
        SELECT
            COALESCE(state, 'unknown') AS state,
            count(*) AS count
        FROM pg_stat_activity
        WHERE backend_type = 'client backend'
        GROUP BY state
        ORDER BY count DESC
    """)

    # Per database
    sql = """
        SELECT
            COALESCE(datname, '-') AS database,
            count(*) AS total,
            count(*) FILTER (WHERE state = 'active') AS active,
            count(*) FILTER (WHERE state = 'idle') AS idle,
            count(*) FILTER (WHERE state = 'idle in transaction') AS idle_in_tx
        FROM pg_stat_activity
        WHERE backend_type = 'client backend'
    """
    params: list = []
    if database:
        sql += " AND datname = %s"
        params.append(database)
    sql += " GROUP BY datname ORDER BY count(*) DESC"

    db_data = c.fetchall(sql, tuple(params) if params else None)

    total_conns = sum(r["count"] for r in state_data)

    sections = [
        (
            "Limits",
            [
                ("max_connections", str(max_conns)),
                ("superuser_reserved", str(reserved)),
                ("Available for users", str(max_conns - reserved)),
            ],
        ),
        (
            "Current Usage",
            [
                ("Total connections", f"{total_conns} / {max_conns}"),
                ("Usage %", f"{round(100.0 * total_conns / max_conns, 1)}%" if max_conns else "-"),
            ],
        ),
        ("By State", [(r["state"], str(r["count"])) for r in state_data]),
    ]

    json_data = {
        "max_connections": max_conns,
        "superuser_reserved": reserved,
        "total": total_conns,
        "by_state": state_data,
        "by_database": db_data,
    }

    out.detail("Connection Statistics", sections, data_for_json=json_data)

    # Per-database table
    if db_data:
        rows = [
            [
                r["database"],
                str(r["total"]),
                str(r["active"]),
                str(r["idle"]),
                str(r["idle_in_tx"]),
            ]
            for r in db_data
        ]

        out.table(
            "Connections per Database",
            [
                ("Database", "cyan"),
                ("Total", ""),
                ("Active", "green"),
                ("Idle", "dim"),
                ("Idle in TX", "yellow"),
            ],
            rows,
            data_for_json=db_data,
        )


@app.command()
def settings(
    ctx: typer.Context,
    filter: Annotated[Optional[str], typer.Option("--filter", "-f", help="Filter settings by name pattern")] = None,
) -> None:
    """Show PostgreSQL configuration parameters."""
    actx: AppContext = ctx.obj
    out = actx.output
    c = actx.client

    sql = """
        SELECT
            name,
            setting,
            unit,
            category,
            short_desc,
            source,
            pending_restart
        FROM pg_settings
    """
    params: list = []
    if filter:
        sql += " WHERE name LIKE %s"
        params.append(f"%{filter}%")
    sql += " ORDER BY category, name"

    rows_data = c.fetchall(sql, tuple(params) if params else None)

    if not rows_data:
        out.info("No settings found matching the filter")
        return

    rows = [
        [
            r["name"],
            r["setting"],
            r["unit"] or "",
            r["source"],
            "[yellow]yes[/yellow]" if r["pending_restart"] else "",
            (r["short_desc"] or "")[:50],
        ]
        for r in rows_data
    ]

    out.table(
        f"PostgreSQL Settings ({len(rows_data)})",
        [
            ("Name", "cyan"),
            ("Value", "green"),
            ("Unit", "dim"),
            ("Source", ""),
            ("Restart?", ""),
            ("Description", "dim"),
        ],
        rows,
        data_for_json=rows_data,
    )


@app.command("wal-status")
def wal_status(ctx: typer.Context) -> None:
    """Show WAL (Write-Ahead Log) status and archiving info."""
    actx: AppContext = ctx.obj
    out = actx.output
    c = actx.client

    # Current LSN
    current_lsn = c.fetchval("SELECT pg_current_wal_lsn()")

    # WAL settings
    wal_level = c.fetchval("SELECT setting FROM pg_settings WHERE name = 'wal_level'")
    archive_mode = c.fetchval("SELECT setting FROM pg_settings WHERE name = 'archive_mode'")
    max_wal_size = c.fetchval("SELECT setting FROM pg_settings WHERE name = 'max_wal_size'")
    min_wal_size = c.fetchval("SELECT setting FROM pg_settings WHERE name = 'min_wal_size'")
    wal_segment_size = c.fetchval("SELECT setting FROM pg_settings WHERE name = 'wal_segment_size'")

    # Checkpoint info
    checkpoint = c.fetchone("""
        SELECT
            checkpoint_lsn,
            redo_lsn,
            checkpoint_time
        FROM pg_control_checkpoint()
    """)

    # Archive stats
    archive = c.fetchone("""
        SELECT
            archived_count,
            last_archived_wal,
            last_archived_time,
            failed_count,
            last_failed_wal,
            last_failed_time
        FROM pg_stat_archiver
    """)

    # Is in recovery?
    is_replica = c.fetchval("SELECT pg_is_in_recovery()")

    sections = [
        (
            "WAL Position",
            [
                ("Current LSN", str(current_lsn) if current_lsn else "-"),
                ("Role", "Standby (replica)" if is_replica else "Primary"),
            ],
        ),
        (
            "WAL Settings",
            [
                ("wal_level", str(wal_level)),
                ("archive_mode", str(archive_mode)),
                ("max_wal_size", str(max_wal_size)),
                ("min_wal_size", str(min_wal_size)),
                ("wal_segment_size", str(wal_segment_size)),
            ],
        ),
    ]

    if checkpoint:
        sections.append(
            (
                "Last Checkpoint",
                [
                    ("Checkpoint LSN", str(checkpoint["checkpoint_lsn"])),
                    ("Redo LSN", str(checkpoint["redo_lsn"])),
                    ("Checkpoint Time", _format_ts(checkpoint["checkpoint_time"])),
                ],
            )
        )

    if archive:
        sections.append(
            (
                "Archiver",
                [
                    ("Archived Count", str(archive["archived_count"])),
                    ("Last Archived WAL", str(archive["last_archived_wal"]) if archive["last_archived_wal"] else "-"),
                    ("Last Archived Time", _format_ts(archive["last_archived_time"])),
                    ("Failed Count", str(archive["failed_count"])),
                    ("Last Failed WAL", str(archive["last_failed_wal"]) if archive["last_failed_wal"] else "-"),
                    ("Last Failed Time", _format_ts(archive["last_failed_time"])),
                ],
            )
        )

    json_data = {
        "current_lsn": str(current_lsn),
        "is_replica": is_replica,
        "wal_level": wal_level,
        "archive_mode": archive_mode,
        "max_wal_size": max_wal_size,
        "min_wal_size": min_wal_size,
        "wal_segment_size": wal_segment_size,
        "checkpoint": dict(checkpoint) if checkpoint else None,
        "archiver": dict(archive) if archive else None,
    }

    out.detail("WAL Status", sections, data_for_json=json_data)


def _usage_style(usage: str) -> str:
    """Style the usage label."""
    if usage == "UNUSED":
        return "[red]UNUSED[/red]"
    if usage == "RARELY":
        return "[yellow]RARELY[/yellow]"
    return "[green]ACTIVE[/green]"


def _cache_ratio_style(ratio: object) -> str:
    """Style cache hit ratio with color based on value."""
    if ratio is None:
        return "-"
    r = float(ratio)
    if r >= 99:
        return f"[green]{r}%[/green]"
    if r >= 90:
        return f"[yellow]{r}%[/yellow]"
    return f"[red]{r}%[/red]"


@app.command()
def explain(
    ctx: typer.Context,
    sql: Annotated[str, typer.Argument(help="SQL query to explain")],
    database: Annotated[str, typer.Option("--db", "-d", help="Target database")] = "postgres",
    analyze_opt: Annotated[
        bool, typer.Option("--analyze", help="Actually execute the query (EXPLAIN ANALYZE)")
    ] = False,
    buffers: Annotated[bool, typer.Option("--buffers", help="Include buffer usage statistics")] = False,
) -> None:
    """Show query execution plan (EXPLAIN)."""
    actx: AppContext = ctx.obj
    out = actx.output

    c = actx.get_client(database=database)
    try:
        options: list[str] = ["FORMAT JSON"]
        if analyze_opt:
            options.append("ANALYZE")
        if buffers:
            options.append("BUFFERS")

        option_str = ", ".join(options)
        explain_sql = f"EXPLAIN ({option_str}) {sql}"

        out.info(f"Running: EXPLAIN ({option_str}) ...")
        rows = c.fetchall(explain_sql)

        if not rows:
            out.info("No plan returned")
            return

        # pg returns EXPLAIN (FORMAT JSON) as a list with one row containing
        # the plan as a JSON array in the first column
        import json as json_mod

        plan_data = rows[0]
        # The key name varies; get the first value
        plan_json = next(iter(plan_data.values()))

        if actx.output.json_mode:
            out.raw_json(plan_json)
            return

        # Pretty-print the JSON plan
        formatted = json_mod.dumps(plan_json, indent=2, default=str)
        out.header("Query Plan")
        out.text(formatted)

        # Extract and display summary if ANALYZE was used
        if analyze_opt and isinstance(plan_json, list) and len(plan_json) > 0:
            plan = plan_json[0]
            if "Planning Time" in plan:
                out.kv("Planning Time", f"{plan['Planning Time']} ms")
            if "Execution Time" in plan:
                out.kv("Execution Time", f"{plan['Execution Time']} ms")
    finally:
        c.close()


@app.command("xid-wraparound")
def xid_wraparound(ctx: typer.Context) -> None:
    """Check transaction ID wraparound risk across all databases."""
    actx: AppContext = ctx.obj
    out = actx.output
    c = actx.client

    rows_data = c.fetchall("""
        SELECT
            datname,
            age(datfrozenxid) AS xid_age,
            datfrozenxid::text AS frozen_xid,
            pg_size_pretty(pg_database_size(datname)) AS size,
            pg_database_size(datname) AS size_bytes
        FROM pg_database
        WHERE datistemplate = false
        ORDER BY age(datfrozenxid) DESC
    """)

    if not rows_data:
        out.info("No databases found")
        return

    max_age = max(r["xid_age"] for r in rows_data)

    rows = [
        [
            r["datname"],
            _xid_age_style(r["xid_age"]),
            r["frozen_xid"],
            r["size"],
        ]
        for r in rows_data
    ]

    out.table(
        "XID Wraparound Status",
        [
            ("Database", "cyan"),
            ("XID Age", ""),
            ("Frozen XID", "dim"),
            ("Size", "green"),
        ],
        rows,
        data_for_json=rows_data,
    )

    # Warn if any database is close to wraparound
    if max_age >= 1_200_000_000:
        out.error(
            f"DANGER: Maximum XID age is {max_age:,}. "
            "Transaction ID wraparound is imminent! Run VACUUM FREEZE immediately."
        )
    elif max_age >= 1_000_000_000:
        out.warn(f"WARNING: Maximum XID age is {max_age:,}. Consider running VACUUM FREEZE on affected databases.")
    elif max_age >= 500_000_000:
        out.warn(f"XID age is {max_age:,}. Monitor closely.")
    else:
        out.success(f"XID age is healthy (max: {max_age:,})")


@app.command("temp-files")
def temp_files(
    ctx: typer.Context,
    database: Annotated[Optional[str], typer.Option("--db", "-d", help="Filter by database")] = None,
) -> None:
    """Show temporary file usage per database."""
    actx: AppContext = ctx.obj
    out = actx.output
    c = actx.client

    sql = """
        SELECT
            datname,
            temp_files,
            pg_size_pretty(temp_bytes) AS temp_size,
            temp_bytes,
            pg_size_pretty(pg_database_size(datname)) AS db_size
        FROM pg_stat_database
        WHERE datname NOT LIKE 'template%%'
    """
    params: list = []
    if database:
        sql += " AND datname = %s"
        params.append(database)
    sql += " ORDER BY temp_bytes DESC"

    rows_data = c.fetchall(sql, tuple(params) if params else None)

    if not rows_data:
        out.info("No databases found")
        return

    rows = [
        [
            r["datname"],
            str(r["temp_files"]),
            r["temp_size"],
            r["db_size"],
        ]
        for r in rows_data
    ]

    total_files = sum(r["temp_files"] for r in rows_data)
    total_bytes = sum(r["temp_bytes"] for r in rows_data)
    total_pretty = c.fetchval("SELECT pg_size_pretty(%s::bigint)", (total_bytes,))

    rows.append(
        [
            "[bold]TOTAL[/bold]",
            f"[bold]{total_files}[/bold]",
            f"[bold]{total_pretty}[/bold]",
            "",
        ]
    )

    out.table(
        "Temporary File Usage",
        [
            ("Database", "cyan"),
            ("Temp Files", "yellow"),
            ("Temp Size", "red"),
            ("DB Size", "green"),
        ],
        rows,
        data_for_json=[
            *rows_data,
            {"datname": "TOTAL", "temp_files": total_files, "temp_size": total_pretty, "temp_bytes": total_bytes},
        ],
    )

    if total_bytes > 1_073_741_824:  # 1 GB
        out.warn("High temporary file usage. Consider increasing work_mem.")


@app.command()
def progress(ctx: typer.Context) -> None:
    """Show progress of running maintenance operations (vacuum, analyze, create index, etc.)."""
    actx: AppContext = ctx.obj
    out = actx.output
    c = actx.client

    found_any = False

    # VACUUM progress (PG 9.6+)
    try:
        vacuum_data = c.fetchall("""
            SELECT
                a.pid,
                a.datname AS database,
                a.query,
                p.phase,
                p.heap_blks_total,
                p.heap_blks_scanned,
                p.heap_blks_vacuumed,
                CASE
                    WHEN p.heap_blks_total > 0
                    THEN round(100.0 * p.heap_blks_vacuumed / p.heap_blks_total, 1)
                    ELSE 0
                END AS pct_complete
            FROM pg_stat_progress_vacuum p
            JOIN pg_stat_activity a ON a.pid = p.pid
        """)
        if vacuum_data:
            found_any = True
            vac_rows = [
                [
                    str(r["pid"]),
                    r["database"],
                    r["phase"],
                    f"{r['pct_complete']}%",
                    str(r["heap_blks_total"]),
                    str(r["heap_blks_vacuumed"]),
                ]
                for r in vacuum_data
            ]
            out.table(
                f"VACUUM Progress ({len(vacuum_data)})",
                [
                    ("PID", ""),
                    ("Database", "cyan"),
                    ("Phase", ""),
                    ("Complete", "green"),
                    ("Total Blocks", "dim"),
                    ("Vacuumed", "dim"),
                ],
                vac_rows,
                data_for_json=vacuum_data,
            )
    except DatabaseError:
        pass

    # ANALYZE progress (PG 13+)
    try:
        analyze_data = c.fetchall("""
            SELECT
                a.pid,
                a.datname AS database,
                p.phase,
                p.sample_blks_total,
                p.sample_blks_scanned,
                CASE
                    WHEN p.sample_blks_total > 0
                    THEN round(100.0 * p.sample_blks_scanned / p.sample_blks_total, 1)
                    ELSE 0
                END AS pct_complete
            FROM pg_stat_progress_analyze p
            JOIN pg_stat_activity a ON a.pid = p.pid
        """)
        if analyze_data:
            found_any = True
            ana_rows = [[str(r["pid"]), r["database"], r["phase"], f"{r['pct_complete']}%"] for r in analyze_data]
            out.table(
                f"ANALYZE Progress ({len(analyze_data)})",
                [("PID", ""), ("Database", "cyan"), ("Phase", ""), ("Complete", "green")],
                ana_rows,
                data_for_json=analyze_data,
            )
    except DatabaseError:
        pass

    # CREATE INDEX progress (PG 12+)
    try:
        index_data = c.fetchall("""
            SELECT
                a.pid,
                a.datname AS database,
                p.phase,
                p.lockers_total,
                p.lockers_done,
                p.blocks_total,
                p.blocks_done,
                p.tuples_total,
                p.tuples_done,
                CASE
                    WHEN p.blocks_total > 0
                    THEN round(100.0 * p.blocks_done / p.blocks_total, 1)
                    ELSE 0
                END AS pct_complete
            FROM pg_stat_progress_create_index p
            JOIN pg_stat_activity a ON a.pid = p.pid
        """)
        if index_data:
            found_any = True
            idx_rows = [
                [
                    str(r["pid"]),
                    r["database"],
                    r["phase"],
                    f"{r['pct_complete']}%",
                    str(r["tuples_total"]),
                    str(r["tuples_done"]),
                ]
                for r in index_data
            ]
            out.table(
                f"CREATE INDEX Progress ({len(index_data)})",
                [
                    ("PID", ""),
                    ("Database", "cyan"),
                    ("Phase", ""),
                    ("Complete", "green"),
                    ("Tuples Total", "dim"),
                    ("Tuples Done", "dim"),
                ],
                idx_rows,
                data_for_json=index_data,
            )
    except DatabaseError:
        pass

    # CLUSTER progress (PG 12+)
    try:
        cluster_data = c.fetchall("""
            SELECT
                a.pid,
                a.datname AS database,
                p.phase,
                p.heap_blks_total,
                p.heap_blks_scanned,
                CASE
                    WHEN p.heap_blks_total > 0
                    THEN round(100.0 * p.heap_blks_scanned / p.heap_blks_total, 1)
                    ELSE 0
                END AS pct_complete
            FROM pg_stat_progress_cluster p
            JOIN pg_stat_activity a ON a.pid = p.pid
        """)
        if cluster_data:
            found_any = True
            cls_rows = [[str(r["pid"]), r["database"], r["phase"], f"{r['pct_complete']}%"] for r in cluster_data]
            out.table(
                f"CLUSTER Progress ({len(cluster_data)})",
                [("PID", ""), ("Database", "cyan"), ("Phase", ""), ("Complete", "green")],
                cls_rows,
                data_for_json=cluster_data,
            )
    except DatabaseError:
        pass

    # BASEBACKUP progress (PG 13+)
    try:
        backup_data = c.fetchall("""
            SELECT
                a.pid,
                p.phase,
                p.backup_total,
                p.backup_streamed,
                CASE
                    WHEN p.backup_total > 0
                    THEN round(100.0 * p.backup_streamed / p.backup_total, 1)
                    ELSE 0
                END AS pct_complete
            FROM pg_stat_progress_basebackup p
            JOIN pg_stat_activity a ON a.pid = p.pid
        """)
        if backup_data:
            found_any = True
            bak_rows = [
                [str(r["pid"]), r["phase"], f"{r['pct_complete']}%", str(r["backup_total"]), str(r["backup_streamed"])]
                for r in backup_data
            ]
            out.table(
                f"BASEBACKUP Progress ({len(backup_data)})",
                [("PID", ""), ("Phase", ""), ("Complete", "green"), ("Total Bytes", "dim"), ("Streamed", "dim")],
                bak_rows,
                data_for_json=backup_data,
            )
    except DatabaseError:
        pass

    # COPY progress (PG 14+)
    try:
        copy_data = c.fetchall("""
            SELECT
                a.pid,
                a.datname AS database,
                p.type,
                p.bytes_processed,
                p.bytes_total,
                p.tuples_processed,
                p.tuples_excluded,
                CASE
                    WHEN p.bytes_total > 0
                    THEN round(100.0 * p.bytes_processed / p.bytes_total, 1)
                    ELSE 0
                END AS pct_complete
            FROM pg_stat_progress_copy p
            JOIN pg_stat_activity a ON a.pid = p.pid
        """)
        if copy_data:
            found_any = True
            cp_rows = [
                [str(r["pid"]), r["database"], r["type"], f"{r['pct_complete']}%", str(r["tuples_processed"])]
                for r in copy_data
            ]
            out.table(
                f"COPY Progress ({len(copy_data)})",
                [("PID", ""), ("Database", "cyan"), ("Type", ""), ("Complete", "green"), ("Tuples", "")],
                cp_rows,
                data_for_json=copy_data,
            )
    except DatabaseError:
        pass

    if not found_any:
        out.success("No maintenance operations currently in progress")


def _xid_age_style(age: int) -> str:
    """Style XID age with color based on proximity to wraparound."""
    if age >= 1_200_000_000:
        return f"[bold red]{age:,}[/bold red] DANGER"
    if age >= 1_000_000_000:
        return f"[red]{age:,}[/red] WARNING"
    if age >= 500_000_000:
        return f"[yellow]{age:,}[/yellow]"
    return f"[green]{age:,}[/green]"
