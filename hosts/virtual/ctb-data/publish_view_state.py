"""Publish the typed public status and trade read view, never producer state trees."""

import argparse
import contextlib
import datetime as dt
import fcntl
import hashlib
import json
import os
import re
import stat
import tempfile
from collections.abc import Iterator
from pathlib import Path

import polars as pl
from ctb_bitvavo.data_contracts import current_contract
from ctb_bitvavo.storage import (
    MAX_MANIFEST_BYTES,
    InvalidCapture,
    artifact_candidates,
    json_loads,
)
from ctb_bitvavo.trade_capture import read_capture_scopes
from ctb_bitvavo.trade_records import (
    TradeRecordsArtifact,
    _scope_set_key,
    read_trade_records_artifact,
)
from ctb_bitvavo.trades import MAX_TRADE_LIMIT, TradeScope
from ctb_dagster_runtime.public_data_coverage import (
    MAX_INDEX_BYTES,
    MAX_OUTPUT_BYTES,
    MAX_STATE_BYTES,
    SNAPSHOT_PATH,
    CoverageIndexV1,
    validate_shard,
)
from ctb_dagster_runtime.public_history_status_port import (
    MAX_SNAPSHOT_BYTES,
    StatusSnapshot,
)
from ctb_dagster_runtime.public_history_status_port import (
    SNAPSHOT_PATH as HISTORY,
)
from publish import (
    CURATED,
    DATA,
    fixed_dir,
    promote,
    read_safe,
    require,
    sync_dir,
    target_path,
    verify_mount,
    write,
)

COVERAGE = SNAPSHOT_PATH.parent
SOURCE_TRADES = Path("var/ingestion/bitvavo/trades")
TRADE_DAY = dt.date(2026, 12, 6)
IDENTIFIER = re.compile(r"[a-f0-9]{64}")
PARQUET_LIMIT = 32 * 1024 * 1024


@contextlib.contextmanager
def open_source_directory(root: Path, relative: Path) -> Iterator[int]:
    """Keep the same no-follow and device boundary as read_safe."""
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    with contextlib.ExitStack() as stack:
        fd = os.open(root, flags)
        stack.callback(os.close, fd)
        device = os.fstat(fd).st_dev
        for part in relative.parts:
            fd = os.open(part, flags, dir_fd=fd)
            stack.callback(os.close, fd)
            require(os.fstat(fd).st_dev == device, "Unexpected source mount")
        yield fd


def select_trade_receipt(root: Path, scratch: Path, family: Path) -> Path | None:
    """Run native metadata ordering only after safely copying bounded receipts."""
    total = count = 0
    with open_source_directory(root, family) as fd, os.scandir(fd) as entries:
        for index, entry in enumerate(entries):
            require(index < 4096, "Trade artifact directory scan limit")
            if not IDENTIFIER.fullmatch(entry.name) or not entry.is_dir(
                follow_symlinks=False
            ):
                continue
            path = family / entry.name / "manifest.json"
            body = read_safe(root, path, MAX_MANIFEST_BYTES)
            total += len(body)
            count += 1
            require(
                count <= 128 and total <= 8 * MAX_MANIFEST_BYTES,
                "Trade artifact metadata limit",
            )
            dest = scratch / path
            dest.parent.mkdir(parents=True)
            write(dest, body)
    receipts = artifact_candidates(scratch / family, max_entries=128)
    return receipts[0].relative_to(scratch) if receipts else None


def install_bytes(
    live: Path, stage: Path, target: Path, content: bytes, *, latest: bool = False
) -> None:
    directory = fixed_dir(live, target.parent)
    dest = directory / target.name
    try:
        before = read_safe(live, target, MAX_OUTPUT_BYTES)
    except FileNotFoundError:
        pass
    else:
        if before == content:
            return
        require(latest, f"Immutable public view object collision: {target}")
    staged = stage / "view-install"
    write(staged, content)
    staged.replace(dest)
    sync_dir(directory)
    require(
        read_safe(live, target, len(content)) == content,
        "Public view readback mismatch",
    )


def coverage(root: Path, live: Path, stage: Path) -> int:
    latest = read_safe(root, COVERAGE / "latest.json", MAX_INDEX_BYTES)
    json_loads(latest)
    index = CoverageIndexV1.model_validate_json(latest)
    require(
        sum(desc.bytes for desc in index.shards) <= MAX_STATE_BYTES,
        "Coverage shard aggregate exceeds the producer bound",
    )
    generation = Path("generations") / f"{index.snapshot_id}.json"
    require(
        read_safe(root, COVERAGE / generation, MAX_INDEX_BYTES) == latest,
        "Coverage pointer differs from the immutable generation",
    )
    objects = {}
    for desc in index.shards:
        name = Path("objects") / f"{desc.shard_id}.json"
        body = read_safe(root, COVERAGE / name, desc.bytes)
        json_loads(body)
        validate_shard(index, index.snapshot_id, desc.shard_id, body)
        objects[name] = body
    target = COVERAGE.relative_to("var")
    for name, body in objects.items():
        install_bytes(live, stage, target / name, body)
    install_bytes(live, stage, target / generation, latest)
    install_bytes(live, stage, target / "latest.json", latest, latest=True)
    return len(objects)


def history(root: Path, live: Path, stage: Path) -> str:
    body = read_safe(root, HISTORY, MAX_SNAPSHOT_BYTES)
    fields = json_loads(body)
    snapshot = StatusSnapshot.model_validate_json(body)
    require(
        {
            "schema_version",
            "producer",
            "snapshot_id",
            "coverage",
            "verification",
            "consistency",
        }
        <= fields.keys()
        and type(fields["schema_version"]) is int,
        "Missing or invalid public history identity",
    )
    install_bytes(live, stage, HISTORY.relative_to("var"), body, latest=True)
    return snapshot.availability


def check_trade_lineage(manifest: TradeRecordsArtifact) -> None:
    """Keep receipt references in the exact public lineage without opening it."""
    for item in manifest.inputs:
        scope, source = item.scope, item.artifact
        base = Path("bitvavo/public/trades") / scope.market / scope.key
        normalized = Path("var/data/normalized") / base
        canonical = Path("var/data/canonical") / base
        raw = Path("var/provenance/raw-discovery")
        artifact = normalized / source.artifact_id
        require(
            source.manifest_path == (artifact / "manifest.json").as_posix()
            and source.parquet_path == (artifact / "data.parquet").as_posix()
            and source.raw_manifest_path
            == (raw / f"{source.capture_id}.json").as_posix()
            and IDENTIFIER.fullmatch(source.input_artifact_id or "")
            and source.input_manifest_path
            == (canonical / str(source.input_artifact_id) / "manifest.json").as_posix(),
            "Unexpected trade lineage paths",
        )
        for rejection in source.rejected_candidates:
            path = Path(rejection.get("manifest_path", ""))
            require(
                (path.parent == raw and re.fullmatch(r"[a-f0-9-]{36}\.json", path.name))
                or (
                    path.parent.parent in (normalized, canonical)
                    and IDENTIFIER.fullmatch(path.parent.name)
                    and path.name == "manifest.json"
                ),
                "Unexpected trade rejection path",
            )


def copy_trade_checkpoint(
    root: Path, candidate: Path, checkpoint: Path
) -> tuple[bytes, bytes] | None:
    try:
        state = read_safe(root, checkpoint / "state.json", MAX_MANIFEST_BYTES)
    except FileNotFoundError:
        return None
    definition = read_safe(root, checkpoint / "root.json", MAX_MANIFEST_BYTES)
    with open_source_directory(root, checkpoint / ".advance"):
        pass
    json_loads(definition)
    json_loads(state)

    # Native readers run against the sealed, no-follow copy, including the empty
    # directory that the dashboard locks when reading the checkpoint.
    (candidate / checkpoint / ".advance").mkdir(parents=True)
    write(candidate / checkpoint / "root.json", definition)
    write(candidate / checkpoint / "state.json", state)
    return definition, state


def trade_records(root: Path, live: Path, stage: Path, day: dt.date) -> int | None:
    require(day == TRADE_DAY, "Trade day is outside the public allowlist")
    start = dt.datetime.combine(day, dt.time.min, dt.UTC)
    scope = TradeScope(
        market="BTC-EUR",
        start=start,
        end=start + dt.timedelta(days=1),
        limit=MAX_TRADE_LIMIT,
    )
    checkpoint = SOURCE_TRADES / scope.key
    candidate = stage / "verify"
    copied = copy_trade_checkpoint(root, candidate, checkpoint)
    if copied is None:
        return None
    definition, state = copied
    try:
        page = read_capture_scopes(candidate, scope)
    except InvalidCapture as error:
        if str(error) in (
            "trade_capture_page_empty",
            "trade_capture_validation_incomplete",
        ):
            return None
        raise
    require(
        page.next_offset is None, "Trade view has more than one prepared scope page"
    )
    key = _scope_set_key(page.scopes)
    family = CURATED / "bitvavo/public/trade-records" / key
    try:
        receipt = select_trade_receipt(root, stage / "receipts", family)
    except FileNotFoundError:
        return None
    if receipt is None:
        return None
    metadata = read_safe(stage / "receipts", receipt, MAX_MANIFEST_BYTES)
    manifest = TradeRecordsArtifact.model_validate_json(metadata)
    parquet = receipt.with_name("data.parquet")
    require(
        manifest.scope_set_key == key
        and {item.scope.key for item in manifest.inputs}
        == {item.key for item in page.scopes}
        and receipt.parent.name == manifest.artifact_id
        and receipt.as_posix() == manifest.manifest_path
        and parquet.as_posix() == manifest.parquet_path,
        "Unexpected trade artifact scope",
    )
    check_trade_lineage(manifest)
    reference, expected_contract = current_contract("trade_records")
    require(manifest.data_contract == reference, "Unexpected trade contract identity")
    odcs = reference.definition_path(root).relative_to(root)
    contract = read_safe(root, odcs, MAX_MANIFEST_BYTES)
    require(contract == expected_contract, "Trade contract bytes do not match")
    data = read_safe(root, parquet, min(PARQUET_LIMIT, manifest.parquet_bytes))
    require(
        len(data) == manifest.parquet_bytes
        and hashlib.sha256(data).hexdigest() == manifest.parquet_sha256,
        "Trade Parquet bytes do not match the receipt",
    )
    payload = {receipt: metadata, parquet: data, odcs: contract}
    for path, body in payload.items():
        dest = candidate / path
        dest.parent.mkdir(parents=True, exist_ok=True)
        write(dest, body)
    verified, _ = read_trade_records_artifact(candidate, candidate / receipt)
    promote(live, stage, {receipt.parent: (metadata, data)}, {odcs: contract})
    for path, body in payload.items():
        require(
            read_safe(live, target_path(path), len(body)) == body,
            "Public trade readback mismatch",
        )
    target = Path("trade-state") / scope.key
    fixed_dir(live, target / ".advance")
    install_bytes(live, stage, target / "root.json", definition)
    install_bytes(live, stage, target / "state.json", state, latest=True)
    return verified.row_count


def publish(uuid: str, day: dt.date) -> None:
    require(re.fullmatch(r"[a-f0-9-]{36}", uuid), "Invalid volume UUID")
    require(day == TRADE_DAY, "Trade day is outside the public allowlist")
    require(os.geteuid() == 0, "Publishing view state requires root")
    require(DATA.resolve(strict=True) == DATA, "Invalid data mount path")
    verify_mount(uuid)
    incoming = DATA / "incoming"
    root = DATA / "producer"
    live = DATA / "snapshots/ctb-dashboard-live"
    for path in (incoming, root, live, live.parent):
        require(path.is_dir() and not path.is_symlink(), "Unsafe public view root")
    for path in (incoming, live, live.parent):
        info = path.stat()
        require(
            info.st_uid == 0 and not info.st_mode & 0o022,
            "Public view destination must be writable only by root",
        )

    lock_fd = os.open(
        incoming / ".ctb-live.lock",
        os.O_WRONLY | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK,
        0o600,
    )
    with os.fdopen(lock_fd, "a") as lock:
        info = os.fstat(lock.fileno())
        require(
            stat.S_ISREG(info.st_mode) and info.st_nlink == 1 and info.st_uid == 0,
            "Unsafe publication lock",
        )
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            print("Deferred: the public snapshot publisher is busy.")
            return
        fixed_dir(live, Path("status"))
        fixed_dir(live, Path("trade-state"))
        operations = {
            "coverage_shards": coverage,
            "history_status": history,
            "trade_rows": lambda src, dest, tmp: trade_records(src, dest, tmp, day),
        }
        results = {}
        for key, operation in operations.items():
            with tempfile.TemporaryDirectory(
                prefix=".ctb-view-state-", dir=incoming
            ) as temp:
                try:
                    result = operation(root, live, Path(temp))
                    results[key] = "not_published" if result is None else result
                except FileNotFoundError:
                    results[key] = "not_published"
                except (
                    KeyError,
                    TypeError,
                    ValueError,
                    OSError,
                    pl.exceptions.PolarsError,
                ) as error:
                    results[key] = f"deferred:{type(error).__name__}"
        print(json.dumps(results, sort_keys=True))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--uuid", required=True)
    parser.add_argument("--trade-day", type=dt.date.fromisoformat, required=True)
    args = parser.parse_args()
    publish(args.uuid, args.trade_day)
