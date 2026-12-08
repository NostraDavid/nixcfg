"""Use the pinned CTB producer's Python environment for these checks."""

# ruff: noqa: S101
import datetime as dt
import json
import shutil
from pathlib import Path

import publish
import publish_view_state as view
import pytest
from ctb_bitvavo.rest import BitvavoResponse
from ctb_bitvavo.trade_capture import advance_trade_capture, read_capture_scopes
from ctb_bitvavo.trade_records import read_trade_records, rebuild_trade_capture
from ctb_bitvavo.trades import MAX_TRADE_LIMIT, TradeScope
from ctb_dagster_runtime import public_data_coverage as coverage_port
from ctb_dagster_runtime import public_history_status_port as history_port

type Paths = tuple[Path, Path, Path]


@pytest.fixture
def paths(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Paths:
    def make_directory(root: Path, relative: Path) -> Path:
        path = root / relative
        path.mkdir(parents=True, exist_ok=True)
        return path

    # Production enforces root ownership; scratch tests run as the current user.
    monkeypatch.setattr(publish, "fixed_dir", make_directory)
    monkeypatch.setattr(view, "fixed_dir", make_directory)
    return (
        make_directory(tmp_path, Path("producer")),
        make_directory(tmp_path, Path("live")),
        make_directory(tmp_path, Path("stage")),
    )


def put(root: Path, path: Path, body: bytes) -> None:
    target = root / path
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(body)


def coverage_generation(
    root: Path,
) -> tuple[coverage_port.CoverageIndexV1, dict[str, bytes], bytes]:
    snapshot = coverage_port.observe_public_coverage(root)
    index, objects = coverage_port.build_generation(snapshot)
    body = index.model_dump_json().encode()
    put(root, view.COVERAGE / "latest.json", body)
    put(root, view.COVERAGE / "generations" / f"{index.snapshot_id}.json", body)
    for key, shard in objects.items():
        put(root, view.COVERAGE / "objects" / f"{key}.json", shard)
    return index, objects, body


def test_coverage_promotes_only_validated_generation(paths: Paths) -> None:
    root, live, stage = paths
    index, objects, body = coverage_generation(root)
    assert objects
    assert view.coverage(root, live, stage) == len(objects)
    status = live / view.COVERAGE.relative_to("var")
    assert (status / "latest.json").read_bytes() == body
    assert (status / "generations" / f"{index.snapshot_id}.json").read_bytes() == body
    for key, content in objects.items():
        assert (status / "objects" / f"{key}.json").read_bytes() == content
    assert view.coverage(root, live, stage) == len(objects)

    newer, objects, _ = coverage_generation(root)
    key, content = next(iter(objects.items()))
    put(root, view.COVERAGE / "objects" / f"{key}.json", b" " * len(content))
    with pytest.raises(ValueError, match=r"shard_integrity|Expecting value"):
        view.coverage(root, live, stage)
    assert (status / "latest.json").read_bytes() == body
    assert not (status / "generations" / f"{newer.snapshot_id}.json").exists()


def test_coverage_rejects_app_aggregate_overflow_before_reading_objects(
    paths: Paths,
) -> None:
    root, live, stage = paths
    index, _, _ = coverage_generation(root)
    bad = index.model_dump(mode="json")
    descriptor = bad["shards"][0]
    bad["shards"] = [
        descriptor
        | {
            "shard_id": f"{i:064x}",
            "sha256": f"{i:064x}",
            "bytes": coverage_port.MAX_OUTPUT_BYTES,
        }
        for i in range(17)
    ]
    put(root, view.COVERAGE / "latest.json", json.dumps(bad).encode())
    with pytest.raises(ValueError, match="aggregate_shard_bytes"):
        view.coverage(root, live, stage)
    assert not list(live.iterdir())


def test_history_enforces_wire_schema_and_keeps_last_good_marker(paths: Paths) -> None:
    root, live, stage = paths
    snapshot = history_port.unavailable(dt.datetime.now(dt.UTC), "state_changed")
    history_port.publish(root, snapshot)
    source = root / view.HISTORY
    body = source.read_bytes()
    assert view.history(root, live, stage) == "unavailable"
    marker = live / view.HISTORY.relative_to("var")
    assert marker.read_bytes() == body

    value = json.loads(body)
    value.pop("snapshot_id")
    source.chmod(0o644)
    source.write_text(json.dumps(value))
    with pytest.raises(ValueError, match="public history identity"):
        view.history(root, live, stage)
    source.write_bytes(body + b" " * history_port.MAX_SNAPSHOT_BYTES)
    with pytest.raises(ValueError, match="Unsafe file"):
        view.history(root, live, stage)
    source.unlink()
    source.symlink_to(marker)
    with pytest.raises(OSError, match="Too many levels of symbolic links"):
        view.history(root, live, stage)
    assert marker.read_bytes() == body


def trade_scope(day: dt.date = view.TRADE_DAY, market: str = "BTC-EUR") -> TradeScope:
    start = dt.datetime.combine(day, dt.time.min, dt.UTC)
    return TradeScope(market=market, start=start, end=start + dt.timedelta(days=1))


def prepare_trade(root: Path, scope: TradeScope) -> dict:
    class FixtureSource:
        def get_trades(
            self, market: str, *, start: int, end: int, limit: int = MAX_TRADE_LIMIT
        ) -> BitvavoResponse:
            assert market == scope.market
            return BitvavoResponse(
                endpoint=scope.endpoint,
                status_code=200,
                headers={},
                request_params={
                    "start": str(start),
                    "end": str(end),
                    "limit": str(limit),
                },
                retrieved_at=scope.end,
                body=json.dumps(
                    [
                        {
                            "id": "one",
                            "timestamp": start + 1,
                            "amount": "1",
                            "price": "2",
                            "side": "buy",
                        }
                    ]
                ).encode(),
            )

    advance_trade_capture(root, scope, FixtureSource(), run_id="capture")
    return rebuild_trade_capture(root, scope, run_id="rebuild").artifact


def test_missing_trade_checkpoint_and_non_allowlisted_scopes(paths: Paths) -> None:
    root, live, stage = paths
    prepare_trade(root, trade_scope(market="ADA-EUR"))
    assert view.trade_records(root, live, stage, view.TRADE_DAY) is None
    with pytest.raises(ValueError, match="allowlist"):
        view.trade_records(root, live, stage, view.TRADE_DAY - dt.timedelta(days=1))
    assert not list(live.iterdir())


def test_trade_reads_through_native_reader_from_only_read_view_mounts(
    paths: Paths, tmp_path: Path
) -> None:
    root, live, stage = paths
    scope = trade_scope()
    expected = prepare_trade(root, scope)
    checkpoint = view.SOURCE_TRADES / scope.key
    (root / checkpoint / ".advance/private-sentinel").write_text("producer only")
    assert view.trade_records(root, live, stage, scope.start.date()) == 1
    stage = tmp_path / "replay"
    stage.mkdir()
    assert view.trade_records(root, live, stage, scope.start.date()) == 1
    assert {path.name for path in live.iterdir()} == {"curated", "odcs", "trade-state"}
    published = live / "trade-state" / scope.key
    assert {path.name for path in published.iterdir()} == {
        ".advance",
        "root.json",
        "state.json",
    }
    assert not list((published / ".advance").iterdir())

    # Model the pod's subPath layout. Native readers take a shared lease
    # on the .advance directory and do not need a writable export.
    consumer = tmp_path / "consumer"
    for destination, source in (
        (view.SOURCE_TRADES, "trade-state"),
        (publish.CURATED, "curated"),
        (publish.ODCS, "odcs"),
    ):
        dest = consumer / destination
        dest.parent.mkdir(parents=True, exist_ok=True)
        # A symlink does not model a mount: the native readers reject symlinks.
        shutil.copytree(live / source, dest)
    page = read_capture_scopes(consumer, scope)
    manifest, frame = read_trade_records(consumer, page.scopes)
    assert manifest.artifact_id == expected["artifact_id"]
    assert frame["trade_id"].to_list() == ["one"]


@pytest.mark.parametrize(
    "attack", ["checkpoint_symlink", "parquet_symlink", "private_ref"]
)
def test_trade_rejects_unsafe_producer_content(paths: Paths, attack: str) -> None:
    root, live, stage = paths
    scope = trade_scope()
    artifact = prepare_trade(root, scope)
    if attack == "private_ref":
        receipt = root / artifact["manifest_path"]
        artifact["inputs"][0]["artifact"]["raw_manifest_path"] = (
            "var/data/private/secret"
        )
        receipt.chmod(0o644)
        receipt.write_text(json.dumps(artifact))
    else:
        relative = (
            view.SOURCE_TRADES / scope.key / "state.json"
            if attack == "checkpoint_symlink"
            else artifact["parquet_path"]
        )
        path = root / relative
        linked = path.with_suffix(".original")
        path.rename(linked)
        path.symlink_to(linked)
    with pytest.raises((OSError, ValueError)):
        view.trade_records(root, live, stage, view.TRADE_DAY)
    assert not list(live.iterdir())
