"""Promote verified, immutable public Curated pairs on a stable NFS mount."""

import argparse
import contextlib
import datetime as dt
import fcntl
import hashlib
import json
import os
import re
import shutil
import stat
import tempfile
from collections.abc import Callable, Iterable, Iterator
from dataclasses import dataclass
from itertools import chain
from pathlib import Path

from ctb_bitvavo.asset_catalogue import (
    CuratedAssetCatalogueManifest,
    read_asset_catalogue_layer_artifact,
)
from ctb_bitvavo.curated import CuratedArtifact
from ctb_bitvavo.data_contracts import current_contract
from ctb_bitvavo.market_catalogue import (
    CuratedMarketCatalogueManifest,
    read_market_catalogue_layer_artifact,
)
from ctb_bitvavo.minute_candles import (
    MinuteArtifact,
    MinuteCandleQuery,
    MinuteOutcome,
    read_minute_candles,
)
from ctb_bitvavo.native_daily import (
    NativeDailyManifest,
    NativeDailyScope,
    read_native_daily_artifact,
)
from ctb_bitvavo.order_book import (
    OrderBookArtifact,
    OrderBookScope,
    read_order_book_artifact,
)
from ctb_bitvavo.order_book_report import (
    CuratedOrderBookReportArtifact,
    OrderBookReportRequest,
    read_order_book_report_artifact,
)
from ctb_bitvavo.query import (
    DailyCandleQuery,
    SelectedDay,
    UnavailableDay,
    read_daily_candles,
)
from ctb_bitvavo.raw import RawStore
from ctb_bitvavo.storage import RawCapture, json_loads
from ctb_bitvavo.ticker_snapshots import (
    CuratedTicker24h,
    CuratedTickerBook,
    CuratedTickerPrices,
    Ticker24hRequest,
    TickerBookRequest,
    TickerPriceRequest,
    read_ticker_snapshot_artifact,
)
from ctb_bitvavo.trade_report import (
    CuratedTradeReportArtifact,
    TradeReportRequest,
    read_curated_trade_report_artifact,
)

DATA = Path("/srv/ctb-data")
MARKETS = ["BTC-EUR", "ADA-EUR"]
MINUTE = dt.timedelta(minutes=1)
SEED_END = dt.datetime(2026, 12, 6, 22, 53, tzinfo=dt.UTC)
SEED_DAILY = dt.date(2026, 12, 6)
DAILY, INTRADAY = "daily-candles", "minute-candles"
CONTRACTS = {
    DAILY: (CuratedArtifact, "01a1178c-a040-77a4-a5cb-17963d521711"),
    INTRADAY: (MinuteArtifact, "01a11cf2-d724-7796-ac84-a69c0cc34602"),
}
CURATED = Path("var/data/curated")
ODCS = Path("var/contracts/odcs")
PUBLIC = CURATED / "bitvavo/public"
IDENTIFIER = re.compile(r"[a-f0-9]{64}")
MANIFEST_LIMIT = 1024 * 1024
PARQUET_LIMIT = 32 * 1024 * 1024
SOURCE_ENTRY_LIMIT = 4096
SOURCE_METADATA_LIMIT = 32 * 1024 * 1024
VIEW_HISTORY = 8
BOOK = OrderBookScope(market="BTC-EUR", depth=10)
BOOK_TREE = Path("bitvavo/public/order-book/BTC-EUR/10")
TRADE_REPORT_SEED = TradeReportRequest(
    market="BTC-EUR",
    start=dt.datetime(2026, 12, 6, 12, 0, tzinfo=dt.UTC),
    end=dt.datetime(2026, 12, 6, 12, 1, tzinfo=dt.UTC),
    limit=1000,
)


def require(ok: object, message: str) -> None:
    if not ok:
        raise ValueError(message)


@contextlib.contextmanager
def open_safe(
    root: Path, path: str | Path, *, directory: bool = False
) -> Iterator[int]:
    """Open components without following links or crossing onto a different device."""
    relative = Path(path)
    require(not relative.is_absolute() and ".." not in relative.parts, "Unsafe source")
    device = root.stat().st_dev
    with contextlib.ExitStack() as stack:
        fd = os.open(root, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        stack.callback(os.close, fd)
        for index, part in enumerate(relative.parts):
            flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK
            if directory or index < len(relative.parts) - 1:
                flags |= os.O_DIRECTORY
            fd = os.open(part, flags, dir_fd=fd)
            stack.callback(os.close, fd)
            require(os.fstat(fd).st_dev == device, "Unexpected source mount")
        yield fd


def read_safe(
    root: Path, path: str | Path, limit: int, *, indexed_at: Path | None = None
) -> bytes:
    """Read a bounded regular file; the producer cannot redirect a read."""
    relative = Path(path)
    with open_safe(root, relative) as fd:
        info = os.fstat(fd)
        safe_links = info.st_nlink == 1
        if indexed_at is not None and info.st_nlink == 2:
            with open_safe(root, indexed_at) as indexed_fd:
                # The producer's Raw lookup index hard-links its public lineage receipt.
                indexed = os.fstat(indexed_fd)
                safe_links = (info.st_dev, info.st_ino) == (
                    indexed.st_dev,
                    indexed.st_ino,
                )
        require(
            stat.S_ISREG(info.st_mode) and safe_links and 0 < info.st_size <= limit,
            f"Unsafe file: {relative}",
        )
        with os.fdopen(fd, "rb", closefd=False) as stream:
            content = stream.read(info.st_size + 1)
        end = os.fstat(fd)
        require(
            len(content) == info.st_size
            and end.st_mtime_ns == info.st_mtime_ns
            and end.st_ctime_ns == info.st_ctime_ns,
            f"Changed file: {relative}",
        )
        return content


def target_path(path: Path) -> Path:
    path = Path(path)
    for base in (CURATED, ODCS):
        if path.is_relative_to(base):
            return Path(base.name) / path.relative_to(base)
    if path.parent == Path("var/provenance/raw-discovery") and re.fullmatch(
        r"[0-9a-f-]{36}\.json", path.name
    ):
        return path.relative_to("var")
    for layer in ("canonical", "normalized"):
        base = Path("var/data") / layer / BOOK_TREE
        if (
            path.parent.parent == base
            and path.name == "manifest.json"
            and IDENTIFIER.fullmatch(path.parent.name)
        ):
            return path.relative_to("var/data")
    raise ValueError("Artifact is outside the publication roots")


def valid(statuses: Iterable[MinuteOutcome | SelectedDay | UnavailableDay]) -> bool:
    return all(
        x.availability == "available" and x.freshness == "current" for x in statuses
    )


def select(
    root: Path, previous: dt.datetime, daily_from: dt.date, now: dt.datetime
) -> tuple[dict[str, str], dt.datetime, dt.date] | None:
    head = now.replace(second=0, microsecond=0) - 2 * MINUTE
    end = min(head, previous + 120 * MINUTE)
    if end <= previous:
        return None
    paths = {}
    start = max(SEED_END - 5 * MINUTE, previous - 5 * MINUTE)
    for market in MARKETS:
        result = read_minute_candles(
            root, MinuteCandleQuery(market=market, start=start, end=end)
        )
        tail = [row for row in result.minutes if row.candle_start >= end - 5 * MINUTE]
        if not result.lookup_complete or len(tail) != 5 or not valid(tail):
            return None
        # A hole inside the newly admitted interval must not be silently skipped.
        following = [row for row in result.minutes if row.candle_start >= previous]
        if len(following) != (end - previous) // MINUTE or not valid(following):
            return None
        for row in result.minutes:
            if valid([row]) and row.manifest_path is not None:
                paths[row.manifest_path] = INTRADAY

    daily_to = (now - 5 * MINUTE).date()
    if daily_to > daily_from:
        upcoming = read_daily_candles(
            root, DailyCandleQuery(markets=MARKETS, start=daily_from, end=daily_to)
        )
        if upcoming.complete and valid(upcoming.days):
            paths.update(
                {
                    row.manifest_path: DAILY
                    for row in upcoming.days
                    if isinstance(row, SelectedDay)
                }
            )
        else:
            daily_to = daily_from
    return paths, end, daily_to


def artifacts(
    root: Path, selected: dict[str, str]
) -> tuple[dict[Path, tuple[bytes, bytes]], dict[Path, bytes]]:
    batches = {}
    contracts = {}
    for ref, dataset in selected.items():
        path = Path(ref)
        parts = path.parts
        require(
            len(parts) == (11 if dataset == INTRADAY else 10)
            and parts[:6] == (*CURATED.parts, "bitvavo", "public", dataset)
            and parts[6] in MARKETS
            and re.fullmatch(r"[a-f0-9]{64}", parts[-2])
            and path.name == "manifest.json",
            "Unexpected public receipt location",
        )
        kind, contract_id = CONTRACTS[dataset]
        raw = read_safe(root, path, 1024 * 1024)
        manifest = kind.model_validate_json(raw)
        parquet = path.with_name("data.parquet")
        require(manifest.parquet_path == parquet.as_posix(), "Unexpected Parquet path")
        body = read_safe(root, parquet, min(32 * 1024 * 1024, manifest.parquet_bytes))
        require(
            len(body) == manifest.parquet_bytes
            and hashlib.sha256(body).hexdigest() == manifest.parquet_sha256,
            "Parquet bytes do not match the receipt",
        )
        contract = manifest.data_contract
        require(
            contract is not None and str(contract.id) == contract_id,
            "Unexpected contract",
        )
        contract_path = contract.definition_path(root).relative_to(root)
        if contract_path not in contracts:
            content = read_safe(root, contract_path, 1024 * 1024)
            require(
                hashlib.sha256(content).hexdigest() == contract.sha256,
                "ODCS hash mismatch",
            )
            contracts[contract_path] = content
        batches[path.parent] = (raw, body)
    return batches, contracts


@dataclass(frozen=True)
class PublicScope:
    directory: Path
    model: type[
        CuratedAssetCatalogueManifest
        | CuratedMarketCatalogueManifest
        | CuratedTicker24h
        | CuratedTickerBook
        | CuratedTickerPrices
        | OrderBookArtifact
        | CuratedOrderBookReportArtifact
        | CuratedTradeReportArtifact
        | NativeDailyManifest
    ]
    contract_id: str
    readback: Callable[[Path, Path], object]


def native_daily_public_scopes(config: Path) -> list[tuple[PublicScope, ...]]:
    data = json_loads(config.read_bytes())
    require(
        isinstance(data, dict) and data.keys() == {"markets", "start", "end"},
        "Invalid native daily publication config",
    )
    markets = data["markets"]
    require(
        isinstance(markets, list)
        and 1 <= len(markets) <= 434
        and all(isinstance(market, str) for market in markets)
        and len(set(markets)) == len(markets),
        "Invalid native daily market cohort",
    )
    contract, _ = current_contract("native_daily_candles")
    scopes = []
    for market in markets:
        window = NativeDailyScope.model_validate_json(
            json.dumps({"market": market, "start": data["start"], "end": data["end"]})
        )
        scopes.append(
            (
                PublicScope(
                    PUBLIC / "native-daily-candles" / market / window.key,
                    NativeDailyManifest,
                    str(contract.id),
                    read_native_daily_artifact,
                ),
            )
        )
    return scopes


def public_scopes(now: dt.datetime) -> Iterator[tuple[PublicScope, ...]]:
    for dataset, model, contract_id, reader in (
        (
            "market-catalogue",
            CuratedMarketCatalogueManifest,
            "01a12e51-e868-73bd-a755-0f131abf30fa",
            read_market_catalogue_layer_artifact,
        ),
        (
            "asset-catalogue",
            CuratedAssetCatalogueManifest,
            "01a12d56-ff20-7794-a97d-4d06af48ca83",
            read_asset_catalogue_layer_artifact,
        ),
    ):
        yield (
            PublicScope(
                PUBLIC / dataset,
                model,
                contract_id,
                lambda root, path, reader=reader: reader(root, path, "curated"),
            ),
        )

    for request, model, contract_id in (
        (
            TickerPriceRequest(),
            CuratedTickerPrices,
            "01a12cba-1594-794b-aa0c-e4a5a0b4c32a",
        ),
        (
            TickerBookRequest(),
            CuratedTickerBook,
            "01a12cf8-1fac-7e2e-8d81-99898daa1e44",
        ),
        (Ticker24hRequest(), CuratedTicker24h, "01a12cf8-1fac-7733-bef4-9c61d66056d0"),
    ):
        yield (
            PublicScope(
                PUBLIC / request.dataset / request.scope_key,
                model,
                contract_id,
                lambda root, path, request=request: read_ticker_snapshot_artifact(
                    root, path, request, layer="curated"
                ),
            ),
        )

    yield (
        PublicScope(
            CURATED / BOOK_TREE,
            OrderBookArtifact,
            "01a13049-4f03-70ea-8b10-0be2e3432397",
            lambda root, path: read_order_book_artifact(
                root, path, BOOK, layer="curated"
            ),
        ),
    )
    report = OrderBookReportRequest(market="BTC-EUR", depth=10)
    yield (
        PublicScope(
            PUBLIC / "order-book-report-levels" / report.key,
            CuratedOrderBookReportArtifact,
            "01a12db4-f336-77d0-a184-32150f76235d",
            lambda root, path: read_order_book_report_artifact(
                root, path, report, layer="curated"
            ),
        ),
    )
    # The native 03:53 UTC pilot requests the minute ending five minutes before its tick.
    end = now.replace(hour=3, minute=48, second=0, microsecond=0)
    if now < end:
        end -= dt.timedelta(days=1)
    windows = [
        TradeReportRequest(
            market="BTC-EUR",
            start=end - dt.timedelta(days=days) - MINUTE,
            end=end - dt.timedelta(days=days),
            limit=1000,
        )
        for days in range(7)
    ]
    yield tuple(
        PublicScope(
            PUBLIC / "trade-report" / request.key,
            CuratedTradeReportArtifact,
            "01a12108-3f8f-77b0-8a54-01bee9cec6c5",
            read_curated_trade_report_artifact,
        )
        for request in windows
    )
    yield (
        PublicScope(
            PUBLIC / "trade-report" / TRADE_REPORT_SEED.key,
            CuratedTradeReportArtifact,
            "01a12108-3f8f-77b0-8a54-01bee9cec6c5",
            read_curated_trade_report_artifact,
        ),
    )


def public_directories(root: Path, directory: Path) -> Iterator[str]:
    try:
        with (
            open_safe(root, directory, directory=True) as fd,
            os.scandir(fd) as entries,
        ):
            for index, entry in enumerate(entries):
                require(index < SOURCE_ENTRY_LIMIT, "Public directory scan limit")
                if IDENTIFIER.fullmatch(entry.name) and entry.is_dir(
                    follow_symlinks=False
                ):
                    yield entry.name
    except FileNotFoundError:
        return


def public_candidates(root: Path, directory: Path) -> list[Path]:
    candidates = []
    read_bytes = 0
    for name in public_directories(root, directory):
        path = directory / name / "manifest.json"
        try:
            content = read_safe(root, path, MANIFEST_LIMIT)
        except (OSError, ValueError):
            continue
        read_bytes += len(content)
        require(read_bytes <= SOURCE_METADATA_LIMIT, "Public manifest scan limit")
        try:
            receipt = json_loads(content)
            observed = dt.datetime.fromisoformat(receipt["source_retrieved_at"])
            created = dt.datetime.fromisoformat(receipt["created_at"])
            capture = receipt["capture_id"]
            require(
                observed.tzinfo and created.tzinfo and isinstance(capture, str),
                "Invalid candidate ordering metadata",
            )
        except (OSError, KeyError, TypeError, ValueError):
            continue
        candidates.append(((observed, capture, created, name), path))
    return [path for _, path in sorted(candidates, reverse=True)]


def order_book_lineage(
    root: Path, checked: Path, manifest: OrderBookArtifact
) -> dict[Path, bytes]:
    """Validate and retain only the public lineage needed by the Curated reader."""
    raw_path = Path("var/provenance/raw-discovery") / f"{manifest.capture_id}.json"
    indexed = RawStore(root)._lookup_directory(BOOK.endpoint, BOOK.request_params)  # noqa: SLF001
    require(
        manifest.raw_manifest_path == raw_path.as_posix(),
        "Unexpected book Raw receipt location",
    )
    raw = read_safe(
        root,
        raw_path,
        MANIFEST_LIMIT,
        indexed_at=indexed.relative_to(root) / raw_path.name,
    )
    raw_target = checked / raw_path
    raw_target.parent.mkdir(parents=True, exist_ok=True)
    write(raw_target, raw)

    capture = RawCapture.model_validate_json(raw)
    require(capture.credential_id is None, "Order-book source was not anonymous")
    documents = {
        raw_path: capture.model_dump_json(
            exclude={"code_environment", "credential_id", "producer_run_id"}
        ).encode()
    }
    paths = {}
    for layer in ("normalized", "canonical"):
        artifact_id = manifest.input_artifact_id
        require(
            artifact_id is not None and IDENTIFIER.fullmatch(artifact_id),
            "Invalid book input",
        )
        path = Path("var/data") / layer / BOOK_TREE / artifact_id / "manifest.json"
        require(
            manifest.input_manifest_path == path.as_posix(), "Unexpected book input"
        )
        content = read_safe(root, path, MANIFEST_LIMIT)
        lineage = OrderBookArtifact.model_validate_json(content)
        parquet = path.with_name("data.parquet")
        require(
            lineage.raw_manifest_path == raw_path.as_posix()
            and lineage.parquet_path == parquet.as_posix(),
            "Unexpected book lineage location",
        )
        target = checked / path
        target.parent.mkdir(parents=True, exist_ok=True)
        write(target, content)
        write(
            checked / parquet,
            read_safe(root, parquet, min(PARQUET_LIMIT, lineage.parquet_bytes)),
        )
        documents[path] = content
        paths[layer] = target
        manifest = lineage

    read_order_book_artifact(checked, paths["canonical"], BOOK, layer="canonical")
    read_order_book_artifact(checked, paths["normalized"], BOOK, layer="normalized")
    return documents


def check_public(
    root: Path, checked: Path, scope: PublicScope, path: Path
) -> tuple[dict[Path, tuple[bytes, bytes]], dict[Path, bytes]]:
    require(
        path.parent.parent == scope.directory
        and path.name == "manifest.json"
        and IDENTIFIER.fullmatch(path.parent.name),
        "Unexpected public receipt location",
    )
    raw = read_safe(root, path, MANIFEST_LIMIT)
    manifest = scope.model.model_validate_json(raw)
    require(
        manifest.layer == "curated"
        and manifest.visibility == "public"
        and manifest.manifest_path == path.as_posix()
        and manifest.artifact_id == path.parent.name,
        "Unexpected public receipt identity",
    )
    parquet = path.with_name("data.parquet")
    require(manifest.parquet_path == parquet.as_posix(), "Unexpected Parquet path")
    body = read_safe(root, parquet, min(PARQUET_LIMIT, manifest.parquet_bytes))
    require(
        len(body) == manifest.parquet_bytes
        and hashlib.sha256(body).hexdigest() == manifest.parquet_sha256,
        "Parquet bytes do not match the receipt",
    )
    contract = manifest.data_contract
    require(
        contract is not None and str(contract.id) == scope.contract_id,
        "Unexpected public contract",
    )
    contract_path = contract.definition_path(root).relative_to(root)
    definition = read_safe(root, contract_path, MANIFEST_LIMIT)
    require(
        hashlib.sha256(definition).hexdigest() == contract.sha256, "ODCS hash mismatch"
    )

    for relative, content in {
        path: raw,
        parquet: body,
        contract_path: definition,
    }.items():
        target = checked / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        write(target, content)
    documents = {contract_path: definition}
    if isinstance(manifest, OrderBookArtifact):
        documents.update(order_book_lineage(root, checked, manifest))
    scope.readback(checked, checked / path)
    return {path.parent: (raw, body)}, documents


def select_public(
    root: Path, scopes: tuple[PublicScope, ...]
) -> tuple[PublicScope, Path] | None:
    for scope in scopes:
        candidates = public_candidates(root, scope.directory)
        if candidates:
            return scope, candidates[0]
    return None


def trim_public_view(
    live: Path, stage: Path, scope: PublicScope, promoted: Path
) -> None:
    directory = target_path(scope.directory)
    if (
        scope.model is CuratedTradeReportArtifact
        and directory.name != TRADE_REPORT_SEED.key
    ):
        family = directory.parent
        windows = []
        for key in public_directories(live, family):
            candidates = public_candidates(live, family / key)
            if not candidates or key in {directory.name, TRADE_REPORT_SEED.key}:
                continue
            receipt = CuratedTradeReportArtifact.model_validate_json(
                read_safe(live, candidates[0], MANIFEST_LIMIT)
            )
            request = receipt.request
            if (
                request.key == key
                and request.market == "BTC-EUR"
                and request.limit == 1000
                and request.trade_id_from is None
                and request.trade_id_to is None
                and request.end - request.start == MINUTE
                and request.end.time() == dt.time(3, 48)
            ):
                windows.append((request.end, family / key))
        older_windows = [
            path for _, path in sorted(windows, reverse=True)[VIEW_HISTORY - 1 :]
        ]
    else:
        older_windows = []
    others = [
        path.parent
        for path in public_candidates(live, directory)
        if path.parent != target_path(promoted)
    ]
    for index, relative in enumerate(older_windows + others[VIEW_HISTORY - 1 :]):
        # Retire only the NFS view entry, after its replacement is complete.
        source = live / relative
        source.rename(stage / f"retired-{index}")
        sync_dir(source.parent)


def extras(
    root: Path,
    live: Path,
    stage: Path,
    now: dt.datetime,
    native_daily_config: Path | None = None,
) -> dict[str, int]:
    """Publish each available allowed scope independently of the candle watermark."""
    completed = {}
    for layer in ("canonical", "normalized", "provenance/raw-discovery"):
        try:
            fixed_dir(live, Path(layer))
        except (OSError, ValueError) as error:
            print(
                f"Deferred public {layer} directory: {type(error).__name__}", flush=True
            )
    native = []
    if native_daily_config is not None:
        try:
            native = native_daily_public_scopes(native_daily_config)
        except (OSError, ValueError) as error:
            print(f"Deferred native daily config: {type(error).__name__}", flush=True)
    for scopes in chain(public_scopes(now), native):
        dataset = scopes[0].directory.relative_to(PUBLIC).parts[0]
        try:
            selected = select_public(root, scopes)
            if selected is None:
                continue
            scope, path = selected
            with tempfile.TemporaryDirectory(prefix="public-", dir=stage) as temporary:
                work = Path(temporary)
                batches, documents = check_public(root, work / "validate", scope, path)
                added = promote(live, work, batches, documents)
                completed[dataset] = completed.get(dataset, 0) + added
                trim_public_view(live, work, scope, path.parent)
        except Exception as error:  # noqa: BLE001
            # Library and I/O failures are confined to this public scope. Do not log
            # producer-supplied receipt data or paths.
            print(f"Deferred public {dataset}: {type(error).__name__}", flush=True)
    return completed


def fixed_dir(root: Path, relative: Path) -> Path:
    entered = root
    for step in relative.parts:
        entered /= step
        try:
            entered.mkdir(mode=0o755)
        except FileExistsError:
            pass
        else:
            entered.chmod(0o755)
        require(
            entered.is_dir()
            and not entered.is_symlink()
            and entered.stat().st_uid == 0,
            f"Unsafe destination directory: {relative}",
        )
    return entered


def sync_dir(path: Path) -> None:
    fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def write(path: Path, content: bytes) -> None:
    with path.open("xb") as stream:
        stream.write(content)
        stream.flush()
        os.fchmod(stream.fileno(), 0o444)
        os.fsync(stream.fileno())


def promote(
    live: Path,
    stage: Path,
    batches: dict[Path, tuple[bytes, bytes]],
    documents: dict[Path, bytes],
) -> int:
    # Validate the whole batch before the first move. Replays never overwrite content.
    for path, content in documents.items():
        dest = live / target_path(path)
        if os.path.lexists(dest):
            require(
                read_safe(live, target_path(path), len(content)) == content,
                "Publication document collision",
            )
    for path, (raw, data) in batches.items():
        target = target_path(path)
        if os.path.lexists(live / target):
            for name, content in (("manifest.json", raw), ("data.parquet", data)):
                require(
                    read_safe(live, target / name, len(content)) == content,
                    "Artifact collision",
                )

    added = 0
    for index, (path, content) in enumerate(documents.items()):
        rel = target_path(path)
        parent = fixed_dir(live, rel.parent)
        dest = parent / rel.name
        if not os.path.lexists(dest):
            staged = stage / f"document-{index}"
            write(staged, content)
            staged.rename(dest)
            sync_dir(parent)
    for index, (path, (raw, data)) in enumerate(batches.items()):
        rel = target_path(path)
        parent = fixed_dir(live, rel.parent)
        dest = parent / rel.name
        if not os.path.lexists(dest):
            staged = stage / f"artifact-{index}"
            staged.mkdir(mode=0o755)
            write(staged / "manifest.json", raw)
            write(staged / "data.parquet", data)
            staged.chmod(0o755)
            sync_dir(staged)
            staged.rename(dest)
            sync_dir(parent)
            added += 1
    return added


def verify_mount(uuid: str) -> None:
    device = (Path("/dev/disk/by-uuid") / uuid).stat()
    mounted = DATA.stat().st_dev
    require(
        stat.S_ISBLK(device.st_mode)
        and device.st_rdev == mounted
        and mounted != Path("/").stat().st_dev,
        "Invalid data device",
    )
    for line in Path("/proc/self/mountinfo").read_text().splitlines():
        mount, _, backing = line.partition(" - ")
        fields = mount.split()
        if fields[4] == str(DATA) and backing.split()[0] == "ext4":
            require(
                {"nodev", "nosuid", "noexec"} <= set(fields[5].split(",")),
                "Missing required mount flags",
            )
            return
    raise ValueError("Approved ext4 disk is not mounted")


def publish_candles(root: Path, live: Path, stage: Path, now: dt.datetime) -> None:
    receipt = live / "publication.json"
    previous, daily_from = SEED_END, SEED_DAILY
    if os.path.lexists(receipt):
        state = json.loads(read_safe(live, receipt.name, 16384))
        previous = dt.datetime.fromisoformat(state["minute_through"])
        daily_from = dt.date.fromisoformat(state["daily_through"])
    require(
        SEED_END <= previous <= now and SEED_DAILY <= daily_from <= now.date(),
        "Invalid publication watermark",
    )
    selected = select(root, previous, daily_from, now)
    if selected is None:
        print("Deferred candle publication: watermark unchanged.")
        return
    paths, end, daily_to = selected
    batches, contracts = artifacts(root, paths)
    added = promote(live, stage, batches, contracts)
    report = {
        "minute_through": end.isoformat(),
        "daily_through": daily_to.isoformat(),
        "new_artifacts": added,
        "markets": MARKETS,
    }
    sealed = stage / receipt.name
    write(sealed, (json.dumps(report, sort_keys=True) + "\n").encode())
    sealed.replace(receipt)
    sync_dir(live)
    print(json.dumps(report, sort_keys=True))


def publish(uuid: str, seed: str, native_daily_config: Path | None = None) -> None:
    require(os.geteuid() == 0, "The publication service must run as root")
    require(DATA.resolve(strict=True) == DATA, "Invalid data mount path")
    verify_mount(uuid)
    incoming, snapshots, root = (
        DATA / name for name in ("incoming", "snapshots", "producer")
    )
    require(
        not any(p.is_symlink() for p in (incoming, snapshots, root)), "Unsafe directory"
    )
    live = snapshots / "ctb-dashboard-live"
    with (incoming / ".ctb-live.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        with tempfile.TemporaryDirectory(prefix=".ctb-live-", dir=incoming) as temp:
            stage = Path(temp)
            if not os.path.lexists(live):
                initial = snapshots / seed
                require(
                    initial.is_dir() and not initial.is_symlink(),
                    "Missing validated seed",
                )
                for path in initial.rglob("*"):
                    info = path.lstat()
                    require(
                        stat.S_ISDIR(info.st_mode)
                        or (stat.S_ISREG(info.st_mode) and info.st_nlink == 1),
                        "Unsafe seed",
                    )
                seeded = stage / "seed"
                shutil.copytree(initial, seeded)
                for directory, _, filenames in os.walk(seeded, topdown=False):
                    folder = Path(directory)
                    for name in filenames:
                        with (folder / name).open("rb") as file:
                            os.fsync(file.fileno())
                    folder.chmod(0o755)
                    sync_dir(folder)
                seeded.rename(live)
                sync_dir(snapshots)
            require(
                live.is_dir() and not live.is_symlink() and live.stat().st_uid == 0,
                "Unsafe live publication directory",
            )
            for name in ("curated", "odcs"):
                base = live / name
                require(
                    base.is_dir() and not base.is_symlink() and base.stat().st_uid == 0,
                    "Unsafe or missing stable mount directory",
                )
            now = dt.datetime.now(dt.UTC)
            publish_candles(root, live, stage, now)
            public = extras(root, live, stage, now, native_daily_config)
            if any(public.values()):
                print(json.dumps({"public_new_artifacts": public}, sort_keys=True))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--uuid", required=True)
    parser.add_argument("--seed", required=True)
    parser.add_argument("--native-daily-config", type=Path)
    args = parser.parse_args()
    require(
        re.fullmatch(r"[a-f0-9-]{36}", args.uuid)
        and re.fullmatch(r"ctb-candles-[0-9]{8}T[0-9]{6}Z", args.seed),
        "Invalid site settings",
    )
    publish(args.uuid, args.seed, args.native_daily_config)
