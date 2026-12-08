"""Use the CTB producer's Python environment to run these publication checks."""

# ruff: noqa: S101
import datetime as dt
import hashlib
import json
from pathlib import Path
from unittest.mock import patch

import publish
from ctb_bitvavo.native_daily import NativeDailyScope, build_native_daily
from ctb_bitvavo.order_book import OrderBookScope, OrderBookStore
from ctb_bitvavo.raw import RawStore
from ctb_bitvavo.rest import BitvavoResponse
from ctb_bitvavo.ticker_snapshots import TickerPriceRequest, TickerPriceStore
from ctb_bitvavo.trade_report import (
    TradeReportRequest,
    build_curated_trade_report,
    build_normalized_trade_report,
    build_trade_report,
)

NOW = dt.datetime(2026, 12, 8, 12, tzinfo=dt.UTC)


def capture(root: Path, endpoint: str, params: dict[str, str], body: object) -> str:
    observation = RawStore(root).capture(
        BitvavoResponse(
            endpoint=endpoint,
            request_params=params,
            status_code=200,
            body=json.dumps(body).encode(),
            headers={},
            retrieved_at=NOW,
        )
    )
    return observation.manifest_path


def ticker(root: Path, *, market: str | None = None, price: str = "123.45") -> Path:
    request = TickerPriceRequest(market=market)
    row = {"market": "BTC-EUR", "price": price}
    capture(root, request.endpoint, request.request_params, row if market else [row])
    store = TickerPriceStore(root, request)
    store.canonical(run_id="test")
    store.normalized(run_id="test")
    return Path(store.curated(run_id="test").manifest_path)


def scope_for(family: str) -> publish.PublicScope:
    return next(
        scope
        for scopes in publish.public_scopes(NOW)
        for scope in scopes
        if scope.directory.relative_to(publish.PUBLIC).parts[0] == family
    )


def create_directories(base: Path, relative: Path) -> Path:
    # Exercise rename/collision behavior as a non-root test user.
    path = base / relative
    path.mkdir(parents=True, exist_ok=True)
    return path


def test_publish_typed_global_ticker_replay_and_collision(tmp_path: Path) -> None:
    root, live, stage = (tmp_path / name for name in ("producer", "live", "stage"))
    for path in (root, live, stage):
        path.mkdir()
    path = ticker(root)
    ignored = ticker(root, market="BTC-EUR")

    with patch.object(publish, "fixed_dir", side_effect=create_directories):
        assert publish.extras(root, live, stage, NOW) == {"ticker-prices": 1}
        assert publish.extras(root, live, stage, NOW) == {"ticker-prices": 0}
        exported = live / publish.target_path(path)
        assert exported.read_bytes() == (root / path).read_bytes()
        assert not (live / publish.target_path(ignored)).exists()
        assert not (live / "raw").exists()
        assert not (live / "publication.json").exists()
        assert len(list((live / "odcs").glob("*/*/*.yaml"))) == 1

        exported.chmod(0o644)
        exported.write_bytes(b"collision")
        assert publish.extras(root, live, stage, NOW) == {}
        assert exported.read_bytes() == b"collision"


def test_native_daily_promotes_only_configured_window_and_market(
    tmp_path: Path,
) -> None:
    root, live, stage = (tmp_path / name for name in ("producer", "live", "stage"))
    for path in (root, live, stage):
        path.mkdir()
    start, end = dt.date(2025, 12, 8), dt.date(2026, 12, 8)
    config = tmp_path / "cohort.json"
    config.write_text(
        json.dumps(
            {"markets": ["BTC-EUR"], "start": start.isoformat(), "end": end.isoformat()}
        ),
        encoding="utf-8",
    )
    approved_paths, excluded_paths = [], []
    for market, stop, paths in (
        ("BTC-EUR", end, approved_paths),
        ("BTC-EUR", end - dt.timedelta(days=1), excluded_paths),
        ("ADA-EUR", end, excluded_paths),
    ):
        scope = NativeDailyScope(market=market, start=start, end=stop)
        capture(
            root,
            scope.endpoint,
            scope.request_params,
            [[scope.window.start, "1", "3", "0.5", "2", "0.25"]],
        )
        publication = build_native_daily(root, scope, run_id="publisher-test")
        for path in (publication.manifest_path, publication.parquet_path):
            paths.append(Path(path))

    with patch.object(publish, "fixed_dir", side_effect=create_directories):
        assert publish.extras(root, live, stage, NOW, config) == {
            "native-daily-candles": 1
        }
        assert publish.extras(root, live, stage, NOW, config) == {
            "native-daily-candles": 0
        }
    for path in approved_paths:
        assert (live / publish.target_path(path)).read_bytes() == (
            root / path
        ).read_bytes()
    assert not any(
        (live / publish.target_path(path)).exists() for path in excluded_paths
    )
    assert not (live / "raw").exists()
    assert not (live / "publication.json").exists()


def test_typed_readback_rejects_resealed_invalid_parquet(tmp_path: Path) -> None:
    root = tmp_path / "producer"
    path = ticker(root)
    parquet = root / path.with_name("data.parquet")
    manifest = root / path
    receipt = json.loads(manifest.read_bytes())
    invalid_parquet = b"not parquet"
    receipt.update(
        parquet_bytes=len(invalid_parquet),
        parquet_sha256=hashlib.sha256(invalid_parquet).hexdigest(),
    )
    parquet.chmod(0o644)
    parquet.write_bytes(invalid_parquet)
    manifest.chmod(0o644)
    manifest.write_text(json.dumps(receipt))
    live = tmp_path / "live"
    stage = tmp_path / "stage"
    live.mkdir()
    stage.mkdir()
    with patch.object(publish, "promote") as promote:
        assert publish.extras(root, live, stage, NOW) == {}
    promote.assert_not_called()
    assert list(stage.iterdir()) == []


def test_promotion_bounds_view_history_without_pruning_producer(tmp_path: Path) -> None:
    root, live, stage = (tmp_path / name for name in ("producer", "live", "stage"))
    live.mkdir()
    stage.mkdir()
    first = ticker(root)
    with (
        patch.object(publish, "fixed_dir", side_effect=create_directories),
        patch.object(publish, "VIEW_HISTORY", 1),
    ):
        assert publish.extras(root, live, stage, NOW) == {"ticker-prices": 1}
        second = ticker(root, price="123.50")
        assert first != second
        assert publish.extras(root, live, stage, NOW) == {"ticker-prices": 1}
    assert (root / first).is_file()
    assert not (live / publish.target_path(first)).exists()
    assert (live / publish.target_path(second)).is_file()


def test_missing_and_linked_scopes_never_enter_promotion(tmp_path: Path) -> None:
    root = tmp_path / "producer"
    root.mkdir()
    stage, live = tmp_path / "stage", tmp_path / "live"
    live.mkdir()
    with (
        patch.object(publish, "read_safe") as read,
        patch.object(publish, "fixed_dir", side_effect=create_directories),
    ):
        assert publish.extras(root, live, stage, NOW) == {}
    read.assert_not_called()
    assert not stage.exists()
    assert sorted(path.name for path in live.iterdir()) == [
        "canonical",
        "normalized",
        "provenance",
    ]
    assert list((live / "provenance/raw-discovery").iterdir()) == []

    outside = tmp_path / "outside"
    outside.mkdir()
    entry = root / scope_for("market-catalogue").directory
    entry.parent.mkdir(parents=True)
    entry.symlink_to(outside, target_is_directory=True)
    with patch.object(publish, "read_safe") as read:
        assert publish.extras(root, live, stage, NOW) == {}
    read.assert_not_called()


def test_book_readback_exports_no_raw_body_or_upstream_parquet(
    tmp_path: Path,
) -> None:
    root = tmp_path / "producer"
    scope = OrderBookScope(market="BTC-EUR", depth=10)
    raw = capture(
        root,
        scope.endpoint,
        scope.request_params,
        {
            "market": "BTC-EUR",
            "nonce": 1,
            "timestamp": 1_760_000_000_000_000_000,
            "bids": [["100.25", "2"]],
            "asks": [["100.5", "3"]],
        },
    )
    store = OrderBookStore(root, scope)
    canonical = store.canonical(raw, run_id="test")
    normalized = store.normalized(canonical["manifest_path"], run_id="test")
    curated = store.curated(normalized["manifest_path"], run_id="test")
    path = Path(curated["manifest_path"])
    live, stage = tmp_path / "live", tmp_path / "stage"
    live.mkdir()
    stage.mkdir()
    with patch.object(publish, "fixed_dir", side_effect=create_directories):
        assert publish.extras(root, live, stage, NOW) == {"order-book": 1}
    for receipt in (canonical, normalized):
        relative = Path(receipt["manifest_path"])
        dest = live / publish.target_path(relative)
        assert dest.read_bytes() == (root / relative).read_bytes()
        assert not dest.with_name("data.parquet").exists()
    assert (live / publish.target_path(path)).is_file()
    raw_receipt = json.loads((live / publish.target_path(Path(raw))).read_bytes())
    assert raw_receipt["visibility"] == "public"
    assert raw_receipt["endpoint"] == "/BTC-EUR/book"
    assert {"credential_id", "response_headers", "producer_run_id"}.isdisjoint(
        raw_receipt
    )
    assert not (live / "raw").exists()
    assert list(stage.iterdir()) == []
    dashboard = tmp_path / "dashboard"
    for source, target in (
        ("curated", "var/data/curated"),
        ("canonical", "var/data/canonical"),
        ("normalized", "var/data/normalized"),
        ("odcs", "var/contracts/odcs"),
        ("provenance", "var/provenance"),
    ):
        dest = dashboard / target
        dest.parent.mkdir(parents=True, exist_ok=True)
        (live / source).rename(dest)
    _, frame = OrderBookStore(dashboard, scope).read_curated()
    assert frame.height == 2


def test_trade_report_uses_the_native_bounded_daily_windows() -> None:
    windows, (seed,) = list(publish.public_scopes(NOW))[-2:]
    assert len(windows) == 7
    for days, scope in enumerate(windows):
        end = NOW.replace(hour=3, minute=48) - dt.timedelta(days=days)
        expected = TradeReportRequest(
            market="BTC-EUR", start=end - publish.MINUTE, end=end, limit=1000
        )
        assert scope.directory == publish.PUBLIC / "trade-report" / expected.key
    assert (
        seed.directory
        == publish.PUBLIC / "trade-report" / publish.TRADE_REPORT_SEED.key
    )


def test_native_trade_report_seed_and_scheduled_window_both_publish(
    tmp_path: Path,
) -> None:
    root, live, stage = (tmp_path / name for name in ("producer", "live", "stage"))
    live.mkdir()
    stage.mkdir()
    end = NOW.replace(hour=3, minute=48)
    scheduled = TradeReportRequest(
        market="BTC-EUR", start=end - publish.MINUTE, end=end, limit=1000
    )
    expected = []
    for request in (publish.TRADE_REPORT_SEED, scheduled):
        capture(root, request.endpoint, request.request_params, [])
        build_trade_report(root, request, run_id="test")
        build_normalized_trade_report(root, request, run_id="test")
        manifest = build_curated_trade_report(root, request, run_id="test")
        expected.append(live / publish.target_path(Path(manifest.manifest_path)))
    with patch.object(publish, "fixed_dir", side_effect=create_directories):
        assert publish.extras(root, live, stage, NOW) == {"trade-report": 2}
        assert publish.extras(root, live, stage, NOW) == {"trade-report": 0}
    assert all(path.is_file() for path in expected)
