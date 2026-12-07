"""Local checks, run with the pinned CTB release's Python and pytest."""

# ruff: noqa: S101
import datetime as dt
import json
from pathlib import Path
from unittest.mock import patch

import project
import pytest


def test_copy_uses_one_newline_convention() -> None:
    stamp = dt.datetime(2020, 1, 1, tzinfo=dt.UTC)
    window = (stamp, stamp + project.MINUTE)
    with patch.object(project, "psql") as db:
        project.apply("local", "BTC-EUR", "1m", window, [(stamp, None)])

    sql = db.call_args.args[1]
    csv = sql.split("COPY stage FROM STDIN WITH (FORMAT csv);\n")[1]
    assert csv.startswith("2020-01-01 00:00:00+00:00,\n\\.\n")
    assert db.call_args.kwargs["end"] == "2020-01-01T00:01:00+00:00"


def test_projection_starts_from_committed_coverage_and_never_uses_open_positions(
    tmp_path: Path,
) -> None:
    day = dt.datetime(2020, 1, 1, tzinfo=dt.UTC)
    minute = project.MINUTE
    head = day + 140 * minute
    receipt = tmp_path / "publication.json"
    receipt.write_text(
        json.dumps(
            {
                "markets": project.MARKETS,
                "minute_through": head.isoformat(),
                "daily_through": day.date().isoformat(),
            }
        )
    )
    current = {
        "1d": (day - project.DAY, day),
        "1m": (day, day + 120 * minute),
    }
    coverage = [
        {
            "market": market,
            "candle_interval": interval,
            "covered_from": start.isoformat(),
            "covered_through": end.isoformat(),
        }
        for market in project.MARKETS
        for interval, (start, end) in current.items()
    ]
    with (
        patch.object(project, "psql", return_value=json.dumps(coverage)),
        patch.object(project, "read_window", return_value=[]) as read,
        patch.object(project, "apply") as write,
    ):
        project.project("local", tmp_path, receipt, None)

    assert [call.args for call in read.call_args_list] == [
        (tmp_path, market, "1m", day + 110 * minute, head) for market in project.MARKETS
    ]
    assert [call.args for call in write.call_args_list] == [
        ("local", market, "1m", (day + 110 * minute, head), [])
        for market in project.MARKETS
    ]

    receipt.write_text(
        json.dumps(
            {
                "markets": ["BTC-EUR", "ETH-EUR"],
                "minute_through": head.isoformat(),
                "daily_through": day.date().isoformat(),
            }
        )
    )
    with pytest.raises(ValueError, match="admitted publication markets"):
        project.bounds(receipt)
